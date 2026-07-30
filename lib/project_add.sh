#!/usr/bin/env bash
# =============================================================================
# lib/project_add.sh — Opção 2: Adicionar Projeto
# =============================================================================
# Pergunta só o essencial e resolve tudo o mais automaticamente: venv, git,
# Node/build, .env, banco Postgres isolado, migrations, entry point do
# Gunicorn, systemd, Nginx e SSL. Qualquer falha crítica no meio do processo
# aciona um rollback (remove_project_resources) para não deixar lixo pela
# metade no servidor.
if [[ -n "${SM_PROJECT_ADD_LOADED:-}" ]]; then
    return 0 2>/dev/null || exit 0
fi
SM_PROJECT_ADD_LOADED=1

_add_abort() {
    local name="$1" reason="$2"
    # Desarma o trap de Ctrl+C (_add_sigint_cleanup) — este ponto já é, ele
    # mesmo, o cleanup; sem isso o trap ficaria armado até o fim do
    # processo e um Ctrl+C mais tarde, já fora do "Adicionar Projeto",
    # tentaria remover um projeto que nem existe mais (ou outro, errado).
    trap - INT
    print_err "Não foi possível concluir a criação do projeto '${name}': ${reason}"
    print_warn "Revertendo o que já havia sido criado..."
    remove_project_resources "$name" --silent
    log_action_user "ERROR" "Criação do projeto '${name}' abortada: ${reason}"
    return 1
}

# _add_sigint_cleanup: se o admin apertar Ctrl+C no meio da criação (ex.:
# achando que o passo de instalar dependências travou, quando só está
# demorando), sem isso o projeto ficaria pela metade no disco — usuário
# Linux, diretórios e talvez banco criados, mas sem systemd/Nginx, e sem
# nenhuma limpeza automática. Instalado logo depois que os primeiros
# recursos reais passam a existir (ver add_project), e desarmado em
# _add_abort/no fim de add_project.
# _kill_descendants <pid> <sinal>: mata recursivamente TODOS os processos
# descendentes de <pid> (filhos, netos, bisnetos...), do mais profundo para
# o mais raso — nunca inclui o próprio <pid>. `pkill -P` sozinho só alcança
# filhos DIRETOS; como spinner_run roda cada etapa em background dentro de
# uma subshell (`"$@" >log 2>&1 &`), um comando como "pip install" acaba
# sendo NETO do processo principal, não filho — por isso a recursão aqui é
# necessária (bug real observado em teste: sem ela, o pip continuava vivo e
# escrevendo arquivos novos DEPOIS do rm -rf da limpeza).
_kill_descendants() {
    local parent="$1" sig="$2" child
    for child in $(pgrep -P "$parent" 2>/dev/null); do
        _kill_descendants "$child" "$sig"
        kill "-${sig}" "$child" 2>/dev/null || true
    done
}

_add_sigint_cleanup() {
    local name="$1"
    # Ignora novos SIGINT a partir daqui — do contrário, o SIGINT que
    # nós mesmos vamos propagar para os processos filhos abaixo poderia
    # nos alcançar de volta e reentrar neste mesmo handler.
    trap '' INT
    echo
    print_warn "Interrompido (Ctrl+C) — desfazendo o que já havia sido criado para '${name}' antes de sair..."

    # Se o Ctrl+C chegou bem no meio de um passo em segundo plano (pip
    # install, npm install, git clone via spinner_run), aquele processo
    # pode continuar escrevendo no diretório do projeto por um instante.
    # Sem isso, o rm -rf feito por remove_project_resources poderia rodar
    # ANTES dele morrer, e arquivos reapareceriam depois da "limpeza".
    # Damos um instante para sair sozinho (INT) e depois forçamos (KILL)
    # qualquer sobra — sempre preservando o processo atual ($$).
    _kill_descendants "$$" INT
    sleep 1
    _kill_descendants "$$" KILL

    remove_project_resources "$name" --silent
    log_action_user "ERROR" "Criação do projeto '${name}' interrompida pelo usuário (Ctrl+C)."
    command -v release_lock >/dev/null 2>&1 && release_lock
    exit 130
}

# _add_suggest_project_name <domínio-ou-ip>: sugere um nome de projeto para
# o admin não precisar inventar um identificador do zero — ele pode sempre
# editar o valor sugerido. Garante que não colida com um projeto existente.
_add_suggest_project_name() {
    local input="$1" slug base i
    if is_ip_address "$input"; then
        slug="app-$(echo "$input" | tr '.' '-')"
    else
        slug="$(echo "$input" | cut -d'.' -f1 | tr '[:upper:]' '[:lower:]' | tr -cd 'a-z0-9-')"
        [[ ${#slug} -lt 3 ]] && slug="app-${slug}"
    fi
    base="$slug"
    i=2
    while [[ -d "${SM_PROJECTS_DIR}/${slug}" ]]; do
        slug="${base}-${i}"
        i=$((i + 1))
    done
    echo "$slug"
}

# --- Etapa 1: perguntas mínimas ---------------------------------------------
# Ordem pensada para reduzir decisões do admin: primeiro perguntamos ONDE o
# projeto vai ser acessado (domínio ou IP da própria VPS/VM), e a partir
# disso já sugerimos um nome de projeto pronto (editável). SSL Let's Encrypt
# só aparece como opção quando faz sentido (não é possível emitir para um IP
# puro, sem domínio).
_add_ask_basic_info() {
    # IPs realmente presentes numa interface de rede desta máquina — usados
    # tanto para o menu de "acessar via IP" quanto para a pergunta avançada
    # de "fixar este projeto em um IP" mais abaixo. Nunca usamos um IP
    # digitado manualmente ("Outro") para fixar o listen do Nginx, porque
    # IPs elásticos/NAT muitas vezes não existem de fato na interface local
    # — o Nginx não consegue fazer bind neles, e isso quebraria o serviço.
    local all_ips ip_count=0
    all_ips="$(detect_server_ips)"
    [[ -n "$all_ips" ]] && ip_count="$(echo "$all_ips" | grep -c .)"

    NEW_BIND_IP=""

    local access_choice
    select_from_menu access_choice "Como este projeto vai ser acessado?" \
        "Por um domínio (ex.: meusite.com.br)" \
        "Pelo IP desta VPS/VM (sem domínio — bom para testes)" \
        || return 1

    if [[ "$access_choice" == "Por um domínio (ex.: meusite.com.br)" ]]; then
        NEW_ACCESS_MODE="domain"
        ask_input NEW_DOMAIN "Domínio (ex.: meusite.com.br)" "" validate_domain || return 1
        check_domain_dns "$NEW_DOMAIN" || confirm_yes_no "Continuar mesmo com o aviso de DNS acima?" "S" || return 1

        # Pergunta avançada, só aparece se fizer sentido (mais de 1 IP nesta
        # VPS/VM) e com padrão "não" — não atrapalha o caso comum de 1 IP só.
        if (( ip_count >= 2 )); then
            echo
            print_info "Este servidor tem ${ip_count} IPs configurados. Por padrão o Nginx deste projeto escuta em todas as interfaces."
            if confirm_yes_no "Fixar este projeto em um IP específico desta VPS/VM (avançado)?" "N"; then
                local ip_menu=()
                while IFS= read -r ip; do ip_menu+=("$ip"); done <<< "$all_ips"
                select_from_menu NEW_BIND_IP "Escolha o IP para fixar este projeto" "${ip_menu[@]}" || NEW_BIND_IP=""
            fi
        fi
    else
        NEW_ACCESS_MODE="ip"
        local chosen ips_menu=()
        if [[ -n "$all_ips" ]]; then
            while IFS= read -r ip; do ips_menu+=("$ip"); done <<< "$all_ips"
            ips_menu+=("Outro (digitar manualmente)")
            select_from_menu chosen "IPs detectados nesta VPS/VM" "${ips_menu[@]}" || return 1
            if [[ "$chosen" == "Outro (digitar manualmente)" ]]; then
                ask_input NEW_DOMAIN "Informe o IP (ex.: 203.0.113.10)" "" validate_ip_address || return 1
            else
                NEW_DOMAIN="$chosen"
                # veio da lista detectada (endereço real de uma interface) —
                # se houver mais de um IP na máquina, fixamos o Nginx nele
                # automaticamente, sem precisar perguntar de novo.
                (( ip_count >= 2 )) && NEW_BIND_IP="$chosen"
            fi
        else
            print_warn "Não consegui detectar IPs automaticamente nesta máquina."
            ask_input NEW_DOMAIN "Informe o IP público desta VPS/VM (ex.: 203.0.113.10)" "" validate_ip_address || return 1
        fi
        print_info "SSL Let's Encrypt não é possível para IP puro — as opções abaixo serão autoassinado ou sem SSL."
    fi

    local suggested_name
    suggested_name="$(_add_suggest_project_name "$NEW_DOMAIN")"
    ask_input NEW_NAME "Nome do projeto" "$suggested_name" validate_project_name || return 1
    print_dim "A pasta do código deste projeto vai ficar em: $(project_app_dir "$NEW_NAME")"

    echo
    local source_choice
    select_from_menu source_choice "De onde vem o código do seu projeto?" \
        "Baixar e instalar direto de um repositório Git (GitHub, GitLab, Bitbucket...)" \
        "Deixar uma app de exemplo por enquanto (envio meus arquivos depois)" \
        || return 1

    NEW_OWN_INSTALLER="no"
    if [[ "$source_choice" == "Baixar e instalar direto de um repositório Git (GitHub, GitLab, Bitbucket...)" ]]; then
        NEW_USE_GIT="yes"
        print_info "Se o repositório for privado, configure o acesso ANTES de continuar (chave SSH sem senha já autorizada neste servidor, ou um token de acesso embutido na própria URL https). O assistente não consegue pedir usuário/senha no meio do processo — se precisar de credencial, a etapa vai falhar rápido com uma mensagem clara, em vez de ficar travada."
        ask_input NEW_REPO_URL "Cole aqui o link do repositório Git do seu projeto (ex.: https://github.com/usuario/projeto.git)" || return 1
        ask_input NEW_BRANCH "Branch a instalar" "main" || return 1
        print_step "Verificando acesso ao repositório (até 15s)..."
        if timeout 15 git ls-remote --exit-code -h "$NEW_REPO_URL" >/dev/null 2>&1; then
            print_ok "Repositório acessível."
        else
            print_warn "Não foi possível confirmar acesso ao repositório agora (pode ser privado sem credencial configurada, não existir, ou a checagem expirou em 15s)."
            confirm_yes_no "Continuar mesmo assim?" "S" || return 1
        fi

        echo
        print_info "Muitos projetos já vêm com seu próprio processo completo de instalação (um script de deploy que configura sozinho venv, banco de dados, systemd, Nginx e SSL — normalmente numa pasta deploy/ com install.sh/update.sh próprios)."
        if confirm_yes_no "Este projeto já tem instalador/deploy próprio (você vai rodá-lo por conta depois de clonado)?" "S"; then
            NEW_OWN_INSTALLER="yes"
            print_dim "Ok — o server-manager só vai criar o usuário Linux, a pasta do projeto e clonar o código. Nada de venv, banco, systemd, Nginx ou SSL automáticos, para não conflitar com o instalador do próprio projeto."
        fi
    else
        NEW_USE_GIT="no"
        NEW_REPO_URL=""
        NEW_BRANCH=""
        print_dim "Ok — vou colocar uma app Flask de exemplo em $(project_app_dir "$NEW_NAME") para você substituir depois pelo seu código (por SSH/SFTP, ou rodando 'Atualizar Projeto' se apontar um Git mais tarde)."
    fi

    if [[ "$NEW_OWN_INSTALLER" == "yes" ]]; then
        NEW_PORT=""
        NEW_SSL_MODE="externo"
    else
        local suggested_port
        suggested_port="$(suggest_free_port)"
        ask_input NEW_PORT "Porta interna do Gunicorn" "$suggested_port" validate_port || return 1

        if [[ "$NEW_ACCESS_MODE" == "ip" ]]; then
            select_from_menu NEW_SSL_MODE "Modo de SSL" "Autoassinado" "Sem SSL" || return 1
        else
            select_from_menu NEW_SSL_MODE "Modo de SSL" "Let's Encrypt" "Autoassinado" "Sem SSL" || return 1
        fi
        case "$NEW_SSL_MODE" in
            "Let's Encrypt")
                NEW_SSL_MODE="letsencrypt"
                ask_input NEW_SSL_EMAIL "E-mail para o Let's Encrypt" "pular" || return 1
                [[ "$NEW_SSL_EMAIL" == "pular" ]] && NEW_SSL_EMAIL=""
                print_info "Lembrete: o DNS de '${NEW_DOMAIN}' precisa apontar para este servidor para a emissão funcionar (já checamos isso acima)."
                ;;
            "Autoassinado") NEW_SSL_MODE="selfsigned" ;;
            "Sem SSL")      NEW_SSL_MODE="none" ;;
        esac
    fi

    echo
    print_step "Resumo"
    print_dim "Nome:      ${NEW_NAME}"
    print_dim "Pasta:     $(project_app_dir "$NEW_NAME")"
    if [[ "$NEW_ACCESS_MODE" == "ip" ]]; then
        print_dim "Acesso:    ${NEW_DOMAIN} (via IP, sem domínio)"
    else
        print_dim "Domínio:   ${NEW_DOMAIN}"
    fi
    print_dim "Git:       ${NEW_USE_GIT} ${NEW_REPO_URL:+(${NEW_REPO_URL} @ ${NEW_BRANCH})}"
    if [[ "$NEW_OWN_INSTALLER" == "yes" ]]; then
        print_dim "Instalador: próprio do projeto (server-manager só prepara a pasta e clona o código)"
    else
        print_dim "Porta:     ${NEW_PORT}"
        print_dim "SSL:       ${NEW_SSL_MODE}"
        [[ -n "$NEW_BIND_IP" ]] && print_dim "IP fixo:   ${NEW_BIND_IP} (Nginx só vai escutar neste endereço)"
    fi
    echo
    confirm_yes_no "Confirmar criação do projeto com esses dados?" "S"
}

# --- Etapa 2: nome do banco/usuário Postgres ---------------------------------
_add_resolve_db_name() {
    local base
    base="$(sanitize_pg_identifier "$NEW_NAME")"
    NEW_DB_NAME="db_${base}"
    NEW_DB_USER="usr_${base}"

    while pg_database_exists "$NEW_DB_NAME" || pg_role_exists "$NEW_DB_USER"; do
        print_warn "Já existe um banco/usuário Postgres chamado '${NEW_DB_NAME}'/'${NEW_DB_USER}'."
        if confirm_yes_no "Deseja informar outro nome de banco?" "S"; then
            ask_input NEW_DB_NAME "Nome do banco de dados" || return 1
            NEW_DB_NAME="$(sanitize_pg_identifier "$NEW_DB_NAME")"
            NEW_DB_USER="usr_${NEW_DB_NAME#db_}"
        else
            return 1
        fi
    done
    return 0
}

# --- Etapa 3: usuário Linux dedicado -----------------------------------------
_add_create_linux_user() {
    local user="$1"
    if id "$user" >/dev/null 2>&1; then
        return 0
    fi
    useradd --system --no-create-home --home-dir "$(project_dir "$NEW_NAME")" --shell /usr/sbin/nologin "$user"
}

# --- Etapa 4: estrutura de diretórios ----------------------------------------
_add_create_directories() {
    local name="$1"
    mkdir -p "$(project_app_dir "$name")" "$(project_venv_dir "$name")" \
             "$(project_uploads_dir "$name")" "$(project_logs_dir "$name")" \
             "$(project_backups_dir "$name")"
}

# --- Etapa 5: código-fonte ----------------------------------------------------
_add_fetch_app_code() {
    local name="$1" app_dir
    app_dir="$(project_app_dir "$name")"
    if [[ "$NEW_USE_GIT" == "yes" ]]; then
        rmdir "$app_dir" 2>/dev/null || true
        git clone --branch "$NEW_BRANCH" --single-branch "$NEW_REPO_URL" "$app_dir"
    else
        cp -a "${SM_ROOT_DIR}/templates/flask_starter/." "$app_dir/"
        print_info "Nenhum repositório informado — foi gerada uma app Flask mínima em app/ para você substituir depois."
    fi
}

# --- Etapa 6: virtualenv + dependências --------------------------------------
_add_setup_venv() {
    local name="$1" venv_dir app_dir
    venv_dir="$(project_venv_dir "$name")"
    app_dir="$(project_app_dir "$name")"

    python3 -m venv "$venv_dir" || return 1
    "${venv_dir}/bin/pip" install --quiet --upgrade pip || return 1
    "${venv_dir}/bin/pip" install --quiet gunicorn || return 1

    if [[ -f "${app_dir}/requirements.txt" ]]; then
        add_step "Instalando dependências (requirements.txt)" \
            "${venv_dir}/bin/pip" install -r "${app_dir}/requirements.txt" \
            || print_warn "Falha ao instalar requirements.txt — revise manualmente depois."
    else
        print_dim "requirements.txt não encontrado — pulando."
    fi
}

# --- Etapa 7: Node/npm sob demanda -------------------------------------------
_add_handle_node() {
    local app_dir="$1"
    [[ -f "${app_dir}/package.json" ]] || { print_dim "package.json não encontrado — pulando Node/npm."; return 0; }

    print_dim "Este projeto tem package.json — instalando Node.js/dependências de front-end. Pode levar alguns minutos; não interrompa."

    if ! command_exists node || ! command_exists npm; then
        add_step "Instalando Node.js (NodeSource)" bash -c \
            'curl -fsSL https://deb.nodesource.com/setup_20.x | bash - && apt-get install -y nodejs' \
            || { print_warn "Não foi possível instalar o Node.js — pulando etapas de npm."; return 1; }
    fi

    add_step "Instalando dependências (npm install)" bash -c "cd '${app_dir}' && npm install" \
        || { print_warn "npm install falhou — revise manualmente depois."; return 1; }

    if grep -q '"build"[[:space:]]*:' "${app_dir}/package.json" 2>/dev/null; then
        add_step "Rodando build do front-end (npm run build)" bash -c "cd '${app_dir}' && npm run build" \
            || print_warn "npm run build falhou — revise manualmente depois."
    fi
}

# --- Etapa 8: .env ------------------------------------------------------------
_add_handle_env_file() {
    local name="$1" app_dir env_file
    app_dir="$(project_app_dir "$name")"
    env_file="$(project_env_file "$name")"

    if [[ ! -f "$env_file" && -f "${app_dir}/.env.example" ]]; then
        cp "${app_dir}/.env.example" "$env_file"
        print_dim ".env criado a partir de .env.example."
    elif [[ ! -f "$env_file" ]]; then
        touch "$env_file"
    fi
    chmod 600 "$env_file"
}

# env_set <arquivo> <chave> <valor> — cria ou substitui uma linha KEY=valor.
env_set() {
    local file="$1" key="$2" value="$3"
    touch "$file"
    if grep -q "^${key}=" "$file" 2>/dev/null; then
        local tmp
        tmp="$(mktemp)"
        awk -v key="$key" -v val="${key}=${value}" '$0 ~ "^" key "=" {print val; next} {print}' "$file" > "$tmp"
        mv "$tmp" "$file"
    else
        echo "${key}=${value}" >> "$file"
    fi
}

# --- Etapa 9: banco de dados ---------------------------------------------------
_add_setup_database() {
    local name="$1" env_file password
    env_file="$(project_env_file "$name")"
    password="$(generate_db_password)"

    create_project_database "$NEW_DB_NAME" "$NEW_DB_USER" "$password" || return 1

    env_set "$env_file" "DATABASE_URL" "postgresql://${NEW_DB_USER}:${password}@localhost:5432/${NEW_DB_NAME}"
    env_set "$env_file" "PROJECT_NAME" "$name"
    env_set "$env_file" "PORT" "$NEW_PORT"
    if ! grep -q '^SECRET_KEY=' "$env_file" 2>/dev/null || grep -q '^SECRET_KEY=changeme' "$env_file" 2>/dev/null; then
        env_set "$env_file" "SECRET_KEY" "$(openssl rand -hex 32)"
    fi
}

# --- Etapa 10: migrations -------------------------------------------------------
_add_run_migrations() {
    local name="$1" app_dir venv_dir flask_app
    app_dir="$(project_app_dir "$name")"
    venv_dir="$(project_venv_dir "$name")"

    [[ -d "${app_dir}/migrations" ]] || { print_dim "Pasta migrations/ não encontrada — pulando."; return 0; }

    if [[ -f "${app_dir}/wsgi.py" ]]; then flask_app="wsgi:app"
    elif [[ -f "${app_dir}/app.py" ]]; then flask_app="app:app"
    else flask_app="app"
    fi

    add_step "Rodando migrations (flask db upgrade)" bash -c \
        "cd '${app_dir}' && FLASK_APP='${flask_app}' '${venv_dir}/bin/flask' db upgrade" \
        || print_warn "flask db upgrade falhou — rode manualmente depois de revisar o projeto."
}

# --- Etapa 11: entry point do Gunicorn -----------------------------------------
_add_resolve_gunicorn_entrypoint() {
    local app_dir="$1"
    if [[ -f "${app_dir}/gunicorn.conf.py" ]] && grep -q '^wsgi_app' "${app_dir}/gunicorn.conf.py" 2>/dev/null; then
        echo ""
        return 0
    fi
    if [[ -f "${app_dir}/wsgi.py" ]] && grep -Eq '^\s*app\s*=' "${app_dir}/wsgi.py"; then
        echo "wsgi:app"
        return 0
    fi
    if [[ -f "${app_dir}/app.py" ]] && grep -Eq '^\s*app\s*=' "${app_dir}/app.py"; then
        echo "app:app"
        return 0
    fi
    local entry
    ask_input entry "Não detectei o ponto de entrada do Gunicorn. Informe módulo:variável (ex.: wsgi:app)" || return 1
    echo "$entry"
}

# --- Etapa 12: systemd + logrotate --------------------------------------------
_add_create_systemd_unit() {
    local name="$1" gunicorn_conf="$2" entrypoint="$3"
    local unit_file="/etc/systemd/system/proj-${name}.service"
    local app_dir env_file venv_dir proj_dir
    app_dir="$(project_app_dir "$name")"
    env_file="$(project_env_file "$name")"
    venv_dir="$(project_venv_dir "$name")"
    proj_dir="$(project_dir "$name")"

    export PROJECT_NAME="$name" LINUX_USER="proj_${name}" APP_DIR="$app_dir" \
           ENV_FILE="$env_file" VENV_DIR="$venv_dir" \
           GUNICORN_CONF="$gunicorn_conf" WSGI_ENTRYPOINT="$entrypoint" PROJECT_DIR="$proj_dir"

    # shellcheck disable=SC2016  # aspas simples são propositais: lista de nomes p/ envsubst restrito
    render_template "${SM_ROOT_DIR}/templates/systemd.service.tpl" "$unit_file" \
        '$PROJECT_NAME $LINUX_USER $APP_DIR $ENV_FILE $VENV_DIR $GUNICORN_CONF $WSGI_ENTRYPOINT $PROJECT_DIR' \
        || return 1

    systemctl daemon-reload
    systemctl enable --now "proj-${name}.service"
}

_add_create_logrotate() {
    local name="$1" log_dir
    log_dir="$(project_logs_dir "$name")"
    export LOG_DIR="$log_dir" LINUX_USER="proj_${name}"
    # shellcheck disable=SC2016  # aspas simples são propositais: lista de nomes p/ envsubst restrito
    render_template "${SM_ROOT_DIR}/templates/logrotate.tpl" "/etc/logrotate.d/proj-${name}" '$LOG_DIR $LINUX_USER'
}

# --- Etapa 13: Nginx + SSL ------------------------------------------------------
_add_create_nginx_and_ssl() {
    local name="$1" app_dir log_dir server_names
    app_dir="$(project_app_dir "$name")"
    log_dir="$(project_logs_dir "$name")"

    # sem "www." no modo IP — não faz sentido para um IP puro
    if [[ "$NEW_ACCESS_MODE" == "ip" ]]; then
        server_names="$NEW_DOMAIN"
    else
        server_names="${NEW_DOMAIN} www.${NEW_DOMAIN}"
    fi

    if [[ "$NEW_SSL_MODE" == "selfsigned" ]]; then
        add_step "Gerando certificado autoassinado" generate_selfsigned_cert "$name" "$NEW_DOMAIN" || return 1
        generate_nginx_vhost "$name" selfsigned "$server_names" "$NEW_PORT" "$app_dir" "$log_dir" \
            "$(selfsigned_cert_path "$name")" "$(selfsigned_key_path "$name")" "$NEW_BIND_IP"
    else
        generate_nginx_vhost "$name" "$NEW_SSL_MODE" "$server_names" "$NEW_PORT" "$app_dir" "$log_dir" \
            "" "" "$NEW_BIND_IP"
    fi

    enable_nginx_vhost "$name"
    add_step "Validando e recarregando o Nginx" test_and_reload_nginx || return 1

    if [[ "$NEW_SSL_MODE" == "letsencrypt" ]]; then
        add_step "Emitindo certificado Let's Encrypt" issue_letsencrypt "$NEW_DOMAIN" "$NEW_SSL_EMAIL" \
            || print_warn "Emissão do Let's Encrypt falhou — o projeto ficará em HTTP até você rodar 'Renovar SSL' ou corrigir o DNS."
    fi
}

# --- Orquestrador principal ----------------------------------------------------
add_project() {
    print_header "ADICIONAR PROJETO"

    if ! is_server_configured; then
        print_err "Rode Servidor → Configurar Servidor antes de adicionar projetos."
        return 1
    fi

    print_wizard_intro

    _add_ask_basic_info || { print_warn "Criação cancelada."; return 1; }
    if [[ "$NEW_OWN_INSTALLER" != "yes" ]]; then
        _add_resolve_db_name || { print_warn "Criação cancelada."; return 1; }
    else
        NEW_DB_NAME=""
        NEW_DB_USER=""
    fi

    local name="$NEW_NAME"

    # A partir daqui já vamos criar recursos reais no sistema — se o admin
    # apertar Ctrl+C a partir deste ponto (ex.: achando que um passo demorado
    # travou), desfazemos tudo automaticamente em vez de deixar o projeto
    # pela metade. Desarmado em _add_abort (falha normal) e no fim desta
    # função (sucesso).
    trap '_add_sigint_cleanup "$name"' INT

    add_step "Criando usuário de sistema dedicado (proj_${name})" _add_create_linux_user "proj_${name}" \
        || { _add_abort "$name" "não foi possível criar o usuário de sistema"; return 1; }

    add_step "Criando estrutura de diretórios" _add_create_directories "$name" \
        || { _add_abort "$name" "não foi possível criar os diretórios"; return 1; }

    # a partir daqui já existe estrutura em disco, então qualquer falha aciona rollback
    project_conf_set "$name" "PROJECT_NAME" "$name"
    project_conf_set "$name" "ACCESS_MODE" "$NEW_ACCESS_MODE"
    project_conf_set "$name" "DOMAIN" "$NEW_DOMAIN"
    project_conf_set "$name" "BIND_IP" "$NEW_BIND_IP"
    project_conf_set "$name" "PORT" "$NEW_PORT"
    project_conf_set "$name" "SSL_MODE" "$NEW_SSL_MODE"
    project_conf_set "$name" "USE_GIT" "$NEW_USE_GIT"
    project_conf_set "$name" "REPO_URL" "$NEW_REPO_URL"
    project_conf_set "$name" "BRANCH" "$NEW_BRANCH"
    project_conf_set "$name" "LINUX_USER" "proj_${name}"
    project_conf_set "$name" "DB_NAME" "$NEW_DB_NAME"
    project_conf_set "$name" "DB_USER" "$NEW_DB_USER"
    project_conf_set "$name" "OWN_INSTALLER" "$NEW_OWN_INSTALLER"
    project_conf_set "$name" "CREATED_AT" "$(date '+%Y-%m-%d %H:%M:%S')"

    add_step "Obtendo código-fonte" _add_fetch_app_code "$name" \
        || { _add_abort "$name" "não foi possível obter o código-fonte"; return 1; }

    if [[ "$NEW_OWN_INSTALLER" == "yes" ]]; then
        # Projeto com instalador/deploy próprio: o server-manager só prepara
        # a pasta (usuário Linux, diretórios, código clonado) e para por
        # aqui — nada de venv/banco/migrations/systemd/Nginx/SSL automáticos,
        # para não competir com o que o próprio instalador do projeto vai
        # configurar sozinho (às vezes até fora de /srv/projects).
        chown -R "proj_${name}:proj_${name}" "$(project_dir "$name")"
        chmod 700 "$(project_conf_file "$name")" 2>/dev/null || true

        trap - INT

        echo
        print_ok "Pasta do projeto '${name}' criada e pronta para receber a instalação!"
        print_dim "Pasta do projeto (código já clonado aqui): $(project_app_dir "$name")"
        print_dim "Usuário Linux dono da pasta:                proj_${name}"
        print_dim "Uploads:                                    $(project_uploads_dir "$name")"
        print_dim "Logs:                                       $(project_logs_dir "$name")"
        print_dim "Backups:                                    $(project_backups_dir "$name")"
        echo
        print_step "Próximos passos"
        print_dim "  1) Entre na pasta do projeto: cd $(project_app_dir "$name")"
        print_dim "  2) Rode o instalador/deploy do próprio projeto (ex.: sudo bash deploy/scripts/install.sh), seguindo as instruções dele."
        print_warn "Nenhum venv, banco de dados, systemd, Nginx ou SSL foi configurado pelo server-manager para este projeto — é tudo por conta do instalador do próprio projeto, para não haver conflito (ex.: dois serviços/vhosts disputando o mesmo domínio)."
        print_dim "Se o instalador do projeto criar recursos FORA de $(project_dir "$name") (outra pasta, outro serviço systemd, outro vhost Nginx), remover este projeto por aqui (Projetos → Remover Projeto) não vai desfazer aquilo — use o desinstalador/rollback do próprio projeto para isso."

        log_action_user "OK" "Pasta do projeto '${name}' preparada (instalador próprio, sem auto-configuração de venv/banco/systemd/Nginx)."
        return 0
    fi

    print_dim "Instalando o ambiente Python e as dependências do projeto — isso pode levar de alguns segundos a alguns minutos dependendo do tamanho do projeto e da velocidade da rede. Não precisa interromper; o spinner girando é normal enquanto isso roda."
    add_step "Criando virtualenv e instalando Gunicorn" _add_setup_venv "$name" \
        || { _add_abort "$name" "falha ao criar o virtualenv"; return 1; }

    _add_handle_node "$(project_app_dir "$name")"

    _add_handle_env_file "$name"

    add_step "Criando banco de dados PostgreSQL isolado" _add_setup_database "$name" \
        || { _add_abort "$name" "falha ao criar o banco de dados"; return 1; }

    _add_run_migrations "$name"

    local entrypoint gunicorn_conf app_dir
    app_dir="$(project_app_dir "$name")"
    entrypoint="$(_add_resolve_gunicorn_entrypoint "$app_dir")" \
        || { _add_abort "$name" "operação cancelada ao informar o ponto de entrada do Gunicorn"; return 1; }
    project_conf_set "$name" "GUNICORN_ENTRYPOINT" "$entrypoint"

    if [[ -f "${app_dir}/gunicorn.conf.py" ]]; then
        gunicorn_conf="${app_dir}/gunicorn.conf.py"
        print_dim "Usando gunicorn.conf.py do próprio projeto."
    else
        local proj_dir log_dir
        proj_dir="$(project_dir "$name")"
        log_dir="$(project_logs_dir "$name")"
        gunicorn_conf="${proj_dir}/gunicorn.conf.py"
        export PROJECT_NAME="$name" PORT="$NEW_PORT" LOG_DIR="$log_dir" PROJECT_DIR="$proj_dir"
        # shellcheck disable=SC2016  # aspas simples são propositais: lista de nomes p/ envsubst restrito
        render_template "${SM_ROOT_DIR}/templates/gunicorn.conf.py.tpl" "$gunicorn_conf" \
            '$PROJECT_NAME $PORT $LOG_DIR $PROJECT_DIR'
    fi

    # dono de tudo é o usuário dedicado, a partir daqui (antes de subir o serviço)
    chown -R "proj_${name}:proj_${name}" "$(project_dir "$name")"
    chmod 600 "$(project_env_file "$name")" "$(project_conf_file "$name")"

    add_step "Criando serviço systemd (proj-${name})" _add_create_systemd_unit "$name" "$gunicorn_conf" "$entrypoint" \
        || { _add_abort "$name" "falha ao criar/iniciar o serviço systemd"; return 1; }

    add_step "Configurando rotação de logs" _add_create_logrotate "$name"

    add_step "Configurando Nginx${NEW_SSL_MODE:+ e SSL}" _add_create_nginx_and_ssl "$name" \
        || print_warn "Houve um problema no Nginx/SSL — o projeto está no ar via systemd, mas revise o vhost manualmente."

    # Projeto criado com sucesso — desarma o trap de Ctrl+C (ver instalação
    # dele mais acima); a partir daqui um Ctrl+C deve ter o comportamento
    # padrão (sair), não tentar "desfazer" um projeto que já está pronto.
    trap - INT

    local ssl_prefix="http"
    [[ "$NEW_SSL_MODE" != "none" ]] && ssl_prefix="http(s)"

    echo
    print_ok "Projeto '${name}' criado com sucesso!"
    print_dim "Pasta do projeto (onde está o código): $(project_app_dir "$name")"
    print_dim "Ambiente virtual (venv):               $(project_venv_dir "$name")"
    print_dim "Logs (Gunicorn/Nginx):                  $(project_logs_dir "$name")"
    print_dim "Variáveis de ambiente (.env):           $(project_env_file "$name")"
    echo
    if [[ "$NEW_ACCESS_MODE" == "ip" ]]; then
        print_dim "Acesso:         ${ssl_prefix}://${NEW_DOMAIN} (via IP desta VPS/VM)"
    else
        print_dim "Domínio:        ${ssl_prefix}://${NEW_DOMAIN}"
    fi
    print_dim "Porta interna:  127.0.0.1:${NEW_PORT}"
    print_dim "Banco:          ${NEW_DB_NAME} (usuário: ${NEW_DB_USER})"
    print_dim "Serviço:        systemctl status proj-${name}"
    print_warn "Senha do banco gerada e salva em $(project_env_file "$name") (chmod 600) — não será mostrada novamente."

    echo
    if [[ "$NEW_USE_GIT" == "no" ]]; then
        print_step "Próximos passos"
        print_dim "Uma app de exemplo está rodando em ${ssl_prefix}://${NEW_DOMAIN} — para colocar seu próprio código:"
        print_dim "  1) Envie seus arquivos para $(project_app_dir "$name") (via SFTP/SCP, como o usuário 'proj_${name}')."
        print_dim "  2) Vá em Projetos → Reiniciar Projeto para o Gunicorn carregar o novo código."
        print_dim "  (Ou, se preferir, remova este projeto e crie de novo apontando para um repositório Git.)"
    else
        print_step "Próximos passos"
        print_dim "Seu projeto já foi baixado do Git e está no ar em ${ssl_prefix}://${NEW_DOMAIN}."
        print_dim "Para atualizar depois de um novo 'git push', use Projetos → Atualizar Projeto."
    fi

    log_action_user "OK" "Projeto '${name}' criado (acesso=${NEW_ACCESS_MODE}:${NEW_DOMAIN}, porta=${NEW_PORT}, ssl=${NEW_SSL_MODE})."
}
