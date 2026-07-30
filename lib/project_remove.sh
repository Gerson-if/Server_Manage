#!/usr/bin/env bash
# =============================================================================
# lib/project_remove.sh — Opção 4: Remover Projeto
# =============================================================================
# remove_project_resources() é a função "de baixo nível" que efetivamente
# desmonta tudo o que existe de um projeto. Ela é usada tanto pelo menu
# interativo (remove_project) quanto pelo rollback automático quando
# "Adicionar Projeto" falha no meio do caminho (lib/project_add.sh).
if [[ -n "${SM_PROJECT_REMOVE_LOADED:-}" ]]; then
    return 0 2>/dev/null || exit 0
fi
SM_PROJECT_REMOVE_LOADED=1

# remove_project_resources <nome> [--silent]
# Cada etapa é best-effort (não aborta se um recurso específico já não
# existir) — o objetivo é sempre deixar o servidor limpo, mesmo partindo de
# um estado parcialmente criado.
remove_project_resources() {
    local name="$1" silent="${2:-}"
    local say=print_step
    [[ "$silent" == "--silent" ]] && say=print_dim

    project_conf_all "$name" 2>/dev/null || true
    local linux_user="${PC_LINUX_USER:-proj_${name}}"
    local db_name="${PC_DB_NAME:-}"
    local db_user="${PC_DB_USER:-}"
    local ssl_mode="${PC_SSL_MODE:-}"
    local domain="${PC_DOMAIN:-}"

    "$say" "Parando e removendo serviço systemd..."
    systemctl stop "proj-${name}.service" 2>/dev/null || true
    systemctl disable "proj-${name}.service" 2>/dev/null || true
    rm -f "/etc/systemd/system/proj-${name}.service"
    systemctl daemon-reload 2>/dev/null || true

    "$say" "Removendo configuração do Nginx..."
    remove_nginx_vhost "$name" 2>/dev/null || true

    "$say" "Removendo rotação de logs..."
    rm -f "/etc/logrotate.d/proj-${name}"

    if [[ -n "$ssl_mode" ]]; then
        "$say" "Removendo certificados SSL..."
        case "$ssl_mode" in
            letsencrypt) [[ -n "$domain" ]] && remove_letsencrypt "$domain" ;;
            selfsigned)  remove_selfsigned_cert "$name" ;;
        esac
    fi

    if [[ -n "$db_name" || -n "$db_user" ]]; then
        "$say" "Removendo banco de dados e usuário PostgreSQL..."
        drop_project_database "$db_name" "$db_user" 2>/dev/null || true
    fi

    "$say" "Removendo usuário de sistema dedicado..."
    if id "$linux_user" >/dev/null 2>&1; then
        userdel "$linux_user" 2>/dev/null || true
    fi

    "$say" "Removendo arquivos do projeto..."
    rm -rf "${SM_PROJECTS_DIR:?}/${name}"

    if [[ "$silent" != "--silent" ]]; then
        print_ok "Recursos do projeto '${name}' removidos."
    fi
}

remove_project() {
    print_header "REMOVER PROJETO"
    print_wizard_intro

    local projects
    mapfile -t projects < <(list_projects)
    if [[ ${#projects[@]} -eq 0 ]]; then
        print_warn "Nenhum projeto cadastrado."
        return 0
    fi

    local name
    select_from_menu name "Escolha o projeto a remover" "${projects[@]}" || return 0

    project_conf_all "$name"
    echo
    print_dim "Domínio: ${PC_DOMAIN:-?}    Porta: ${PC_PORT:-?}    Banco: ${PC_DB_NAME:-?}"

    if confirm_yes_no "Deseja criar um backup do projeto antes de remover?" "S"; then
        backup_project_by_name "$name"
    fi

    if ! confirm_destructive "$name" "Remover permanentemente o projeto '${name}'"; then
        print_warn "Remoção cancelada."
        return 0
    fi

    remove_project_resources "$name"
    log_action_user "OK" "Projeto '${name}' removido."
}
