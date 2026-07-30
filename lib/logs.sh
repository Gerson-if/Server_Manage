#!/usr/bin/env bash
# =============================================================================
# lib/logs.sh — Opção 11: Logs / Rastreamento de Erros
# =============================================================================
# Objetivo: dar ao admin um jeito rápido de ver o que deu errado sem precisar
# decorar caminhos de arquivo (/var/log/..., journalctl -u ..., etc.) e um
# "pacote de diagnóstico" fácil de anexar num pedido de ajuda — SEM nunca
# incluir segredos (.env tem DATABASE_URL com senha e SECRET_KEY).
if [[ -n "${SM_LOGS_LOADED:-}" ]]; then
    return 0 2>/dev/null || exit 0
fi
SM_LOGS_LOADED=1

view_logs() {
    print_header "LOGS E DIAGNÓSTICO"

    local choice
    select_from_menu choice "O que deseja ver?" \
        "Log geral do server-manager (últimas linhas)" \
        "Só avisos/erros do server-manager" \
        "Logs de um projeto (Gunicorn / Nginx / systemd)" \
        "Gerar pacote de diagnóstico (.tar.gz)" \
        || return 0

    case "$choice" in
        "Log geral do server-manager (últimas linhas)")
            _logs_tail_general ""
            ;;
        "Só avisos/erros do server-manager")
            _logs_tail_general "WARN\|ERROR"
            ;;
        "Logs de um projeto (Gunicorn / Nginx / systemd)")
            _logs_view_project
            ;;
        "Gerar pacote de diagnóstico (.tar.gz)")
            _logs_generate_diagnostic
            ;;
    esac
}

# _logs_tail_general [filtro-egrep]: mostra as últimas linhas do log central
# do server-manager, opcionalmente filtrando por nível.
_logs_tail_general() {
    local filter="$1"

    if [[ ! -f "$SM_LOG_FILE" ]]; then
        print_warn "Ainda não existe log em ${SM_LOG_FILE} — nenhuma ação foi registrada ainda."
        return 0
    fi

    echo
    if [[ -n "$filter" ]]; then
        if ! grep -E "$filter" "$SM_LOG_FILE" | tail -n 60; then
            print_dim "Nenhum aviso/erro registrado até agora — bom sinal."
        fi
    else
        tail -n 60 "$SM_LOG_FILE"
    fi
    echo
    print_dim "Arquivo completo: ${SM_LOG_FILE}"
}

# _logs_view_project: escolhe um projeto e mostra um submenu com as fontes de
# log específicas dele (Gunicorn access/error, Nginx access/error, journal do
# systemd do serviço proj-<nome>).
_logs_view_project() {
    local projects
    mapfile -t projects < <(list_projects)
    if [[ ${#projects[@]} -eq 0 ]]; then
        print_warn "Nenhum projeto cadastrado."
        return 0
    fi

    local name
    select_from_menu name "Escolha o projeto" "${projects[@]}" || return 0

    local logs_dir
    logs_dir="$(project_logs_dir "$name")"

    local source
    select_from_menu source "Qual log de '${name}' deseja ver?" \
        "Gunicorn — erro (gunicorn-error.log)" \
        "Gunicorn — acesso (gunicorn-access.log)" \
        "Nginx — erro (nginx-error.log)" \
        "Nginx — acesso (nginx-access.log)" \
        "Serviço systemd (journalctl -u proj-${name})" \
        || return 0

    echo
    case "$source" in
        "Gunicorn — erro (gunicorn-error.log)")
            _logs_tail_file "${logs_dir}/gunicorn-error.log"
            ;;
        "Gunicorn — acesso (gunicorn-access.log)")
            _logs_tail_file "${logs_dir}/gunicorn-access.log"
            ;;
        "Nginx — erro (nginx-error.log)")
            _logs_tail_file "${logs_dir}/nginx-error.log"
            ;;
        "Nginx — acesso (nginx-access.log)")
            _logs_tail_file "${logs_dir}/nginx-access.log"
            ;;
        "Serviço systemd (journalctl -u proj-${name})")
            if command_exists journalctl; then
                journalctl -u "proj-${name}.service" -n 60 --no-pager 2>/dev/null \
                    || print_warn "Não foi possível ler o journal (o serviço já existe?)."
            else
                print_warn "journalctl não disponível neste sistema."
            fi
            ;;
    esac
}

# _logs_tail_file <caminho>: tail -n 60 com aviso se o arquivo ainda não existe
# (comum logo após criar o projeto, antes da primeira requisição/erro).
_logs_tail_file() {
    local file="$1"
    if [[ ! -f "$file" ]]; then
        print_warn "Este log ainda não existe (${file}) — talvez o projeto ainda não tenha gerado esse tipo de evento."
        return 0
    fi
    tail -n 60 "$file"
    echo
    print_dim "Arquivo completo: ${file}"
}

# _logs_generate_diagnostic: empacota informações úteis para diagnosticar
# problemas (logs + metadados + versões do sistema) em um .tar.gz, SEM NUNCA
# incluir .env (segredos) — só .project.conf (metadados, sem senha de app,
# apesar de ter DB_PASSWORD; por isso aplicamos chmod 600 e avisamos o admin).
_logs_generate_diagnostic() {
    print_step "Gerando pacote de diagnóstico..."

    local ts stage_dir out_file
    ts="$(date '+%Y%m%d-%H%M%S')"
    stage_dir="$(mktemp -d)"
    out_file="/root/server-manager-diagnostico-${ts}.tar.gz"

    mkdir -p "${stage_dir}/sistema" "${stage_dir}/server-manager" "${stage_dir}/projetos"

    {
        echo "=== server-manager ==="
        echo "Versão: $(cat "${SM_ROOT_DIR}/VERSION" 2>/dev/null || echo '?')"
        echo "Data: $(date '+%Y-%m-%d %H:%M:%S')"
        echo
        echo "=== Sistema ==="
        uname -a 2>/dev/null
        echo
        [[ -f /etc/os-release ]] && cat /etc/os-release
        echo
        echo "=== Disco ==="
        df -h 2>/dev/null
        echo
        echo "=== Memória ==="
        free -h 2>/dev/null
        echo
        echo "=== Versões ==="
        command_exists python3 && python3 --version 2>&1
        command_exists psql && psql --version 2>&1
        command_exists nginx && nginx -v 2>&1
    } > "${stage_dir}/sistema/info.txt" 2>&1

    if command_exists nginx; then
        nginx -t > "${stage_dir}/sistema/nginx-t.txt" 2>&1 || true
    fi

    # Log central do server-manager (últimas 500 linhas — evita anexar um
    # arquivo gigante acumulado ao longo de meses).
    if [[ -f "$SM_LOG_FILE" ]]; then
        tail -n 500 "$SM_LOG_FILE" > "${stage_dir}/server-manager/server-manager.log"
    fi

    local name proj_dir dest logs_dir
    for name in $(list_projects); do
        proj_dir="${stage_dir}/projetos/${name}"
        mkdir -p "$proj_dir"

        # .project.conf: metadados do projeto (domínio, porta, usuário db...).
        # NÃO inclui .env de propósito — é lá que ficam DATABASE_URL/SECRET_KEY.
        dest="$(project_conf_file "$name")"
        [[ -f "$dest" ]] && cp "$dest" "${proj_dir}/project.conf"

        logs_dir="$(project_logs_dir "$name")"
        if [[ -d "$logs_dir" ]]; then
            local f
            for f in gunicorn-error.log gunicorn-access.log nginx-error.log nginx-access.log; do
                [[ -f "${logs_dir}/${f}" ]] && tail -n 200 "${logs_dir}/${f}" > "${proj_dir}/${f}"
            done
        fi

        if command_exists systemctl; then
            systemctl status "proj-${name}.service" --no-pager 2>/dev/null > "${proj_dir}/systemd-status.txt" || true
        fi
        if command_exists journalctl; then
            journalctl -u "proj-${name}.service" -n 100 --no-pager 2>/dev/null > "${proj_dir}/journal.txt" || true
        fi
    done

    tar -czf "$out_file" -C "$stage_dir" . 2>/dev/null
    rm -rf "$stage_dir"
    chmod 600 "$out_file"

    print_ok "Pacote de diagnóstico gerado em: ${out_file}"
    print_dim "Este arquivo NÃO contém senhas nem o conteúdo de nenhum .env — pode ser compartilhado com segurança para pedir ajuda."
    log_action_user "OK" "Pacote de diagnóstico gerado em ${out_file}."
}
