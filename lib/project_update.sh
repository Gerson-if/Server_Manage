#!/usr/bin/env bash
# =============================================================================
# lib/project_update.sh — Opção 3: Atualizar Projeto
# =============================================================================
if [[ -n "${SM_PROJECT_UPDATE_LOADED:-}" ]]; then
    return 0 2>/dev/null || exit 0
fi
SM_PROJECT_UPDATE_LOADED=1

_update_git_pull() {
    local name="$1" app_dir
    app_dir="$(project_app_dir "$name")"

    if [[ -n "$(git -C "$app_dir" status --porcelain 2>/dev/null)" ]]; then
        print_warn "Há alterações locais não commitadas em ${app_dir}."
        if ! confirm_yes_no "Descartar essas alterações locais e continuar o git pull?" "N"; then
            print_warn "Atualização via Git cancelada — resolva as alterações locais manualmente."
            return 1
        fi
        git -C "$app_dir" reset --hard >/dev/null
        git -C "$app_dir" clean -fd >/dev/null
    fi

    git -C "$app_dir" pull --ff-only
}

_update_reinstall_deps() {
    local name="$1" app_dir venv_dir
    app_dir="$(project_app_dir "$name")"
    venv_dir="$(project_venv_dir "$name")"

    if [[ -f "${app_dir}/requirements.txt" ]]; then
        add_step "Atualizando dependências Python (requirements.txt)" \
            "${venv_dir}/bin/pip" install --quiet -r "${app_dir}/requirements.txt" \
            || print_warn "Falha ao atualizar requirements.txt — revise manualmente."
    fi
}

_update_healthcheck() {
    local name="$1" port
    port="$(project_conf_get "$name" PORT)"

    sleep 1
    if ! systemctl is-active --quiet "proj-${name}.service"; then
        print_err "O serviço proj-${name} não está ativo após o reinício."
        echo "${C_DIM}--- últimas linhas do log ---${C_RESET}"
        journalctl -u "proj-${name}.service" -n 20 --no-pager 2>/dev/null | sed 's/^/    /'
        return 1
    fi

    if [[ -n "$port" ]] && command_exists curl; then
        if curl -fsS --max-time 5 "http://127.0.0.1:${port}/" >/dev/null 2>&1; then
            print_ok "Healthcheck respondeu em http://127.0.0.1:${port}/"
        else
            print_warn "Serviço ativo, mas não obtive resposta HTTP em 127.0.0.1:${port}. Isso pode ser normal se a rota '/' não existir."
        fi
    fi
    return 0
}

update_project() {
    print_header "ATUALIZAR PROJETO"
    print_wizard_intro

    local projects
    mapfile -t projects < <(list_projects)
    if [[ ${#projects[@]} -eq 0 ]]; then
        print_warn "Nenhum projeto cadastrado."
        return 0
    fi

    local name
    select_from_menu name "Escolha o projeto a atualizar" "${projects[@]}" || return 0

    project_conf_all "$name"
    local app_dir linux_user
    app_dir="$(project_app_dir "$name")"
    linux_user="${PC_LINUX_USER:-proj_${name}}"

    if [[ "${PC_OWN_INSTALLER:-no}" == "yes" ]]; then
        print_warn "O projeto '${name}' usa instalador/deploy próprio — o server-manager não gerencia venv/banco/serviço dele."
        if [[ "${PC_USE_GIT:-no}" == "yes" ]] && confirm_yes_no "Ainda assim, rodar 'git pull' em ${app_dir} agora?" "S"; then
            add_step "Atualizando código-fonte (git pull)" _update_git_pull "$name" \
                || { print_err "Atualização abortada."; return 1; }
            chown -R "${linux_user}:${linux_user}" "$(project_dir "$name")"
            print_ok "Código atualizado. Rode agora o atualizador do próprio projeto (ex.: deploy/scripts/update.sh) para aplicar as mudanças."
        else
            print_dim "Nada foi feito — use o atualizador do próprio projeto para aplicar mudanças."
        fi
        log_action_user "OK" "Projeto '${name}' (instalador próprio): git pull manual verificado."
        return 0
    fi

    print_step "Backup automático de segurança antes da atualização"
    backup_project_by_name "$name" "pre_update" 3

    if [[ "${PC_USE_GIT:-no}" == "yes" ]]; then
        add_step "Atualizando código-fonte (git pull)" _update_git_pull "$name" \
            || { print_err "Atualização abortada."; return 1; }
    else
        print_dim "Projeto não usa Git — pulando atualização de código-fonte."
    fi

    _update_reinstall_deps "$name"
    _add_handle_node "$app_dir"
    _add_run_migrations "$name"

    chown -R "${linux_user}:${linux_user}" "$(project_dir "$name")"

    add_step "Reiniciando o serviço (proj-${name})" systemctl restart "proj-${name}.service" \
        || { print_err "Falha ao reiniciar o serviço. Verifique com: systemctl status proj-${name}"; return 1; }

    _update_healthcheck "$name"

    print_ok "Projeto '${name}' atualizado."
    log_action_user "OK" "Projeto '${name}' atualizado."
}
