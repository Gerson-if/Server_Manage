#!/usr/bin/env bash
# =============================================================================
# lib/project_restart.sh — Opção 5: Reiniciar Projeto
# =============================================================================
if [[ -n "${SM_PROJECT_RESTART_LOADED:-}" ]]; then
    return 0 2>/dev/null || exit 0
fi
SM_PROJECT_RESTART_LOADED=1

restart_project() {
    print_header "REINICIAR PROJETO"

    local projects
    mapfile -t projects < <(list_projects)
    if [[ ${#projects[@]} -eq 0 ]]; then
        print_warn "Nenhum projeto cadastrado."
        return 0
    fi

    local name
    select_from_menu name "Escolha o projeto a reiniciar" "${projects[@]}" || return 0

    project_conf_all "$name"
    if [[ "${PC_OWN_INSTALLER:-no}" == "yes" ]]; then
        print_warn "O projeto '${name}' usa instalador/deploy próprio — o server-manager não criou nenhum serviço systemd para ele."
        print_dim "Use o comando de reinício do próprio projeto (ex.: dentro de $(project_app_dir "$name"), algo como 'sudo systemctl restart <serviço-do-projeto>' ou o script de deploy dele)."
        return 0
    fi

    add_step "Reiniciando proj-${name}" systemctl restart "proj-${name}.service"
    sleep 1

    if systemctl is-active --quiet "proj-${name}.service"; then
        print_ok "Projeto '${name}' reiniciado e ativo."
        log_action_user "OK" "Projeto '${name}' reiniciado."
    else
        print_err "O serviço proj-${name} não ficou ativo. Últimas linhas do log:"
        journalctl -u "proj-${name}.service" -n 30 --no-pager 2>/dev/null | sed 's/^/    /'
        log_action_user "ERROR" "Falha ao reiniciar o projeto '${name}'."
    fi
}
