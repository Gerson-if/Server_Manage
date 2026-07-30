#!/usr/bin/env bash
# =============================================================================
# lib/restore.sh — Opção 8: Restaurar Backup
# =============================================================================
if [[ -n "${SM_RESTORE_LOADED:-}" ]]; then
    return 0 2>/dev/null || exit 0
fi
SM_RESTORE_LOADED=1

# list_backup_points <projeto>: cada "ponto" de backup é identificado pelo
# sufixo <rótulo>_<timestamp> compartilhado entre db_*/files_*/env_*.
# Baseamos a lista em files_*.tar.gz porque o backup de arquivos é sempre
# gerado (diferente do dump de banco, que só existe se o projeto tiver DB).
list_backup_points() {
    local name="$1" dir f base
    dir="$(project_backups_dir "$name")"
    shopt -s nullglob
    for f in "${dir}"/files_*.tar.gz; do
        base="$(basename "$f")"
        base="${base#files_}"
        base="${base%.tar.gz}"
        echo "$base"
    done | sort -r
    shopt -u nullglob
}

restore_backup() {
    print_header "RESTAURAR BACKUP"
    print_wizard_intro

    local projects
    mapfile -t projects < <(list_projects)
    if [[ ${#projects[@]} -eq 0 ]]; then
        print_warn "Nenhum projeto cadastrado."
        return 0
    fi

    local name
    select_from_menu name "Escolha o projeto" "${projects[@]}" || return 0

    local points
    mapfile -t points < <(list_backup_points "$name")
    if [[ ${#points[@]} -eq 0 ]]; then
        print_warn "Nenhum backup encontrado para '${name}'."
        return 0
    fi

    local point
    select_from_menu point "Escolha o backup a restaurar (mais recente primeiro)" "${points[@]}" || return 0

    print_warn "Isso vai sobrescrever o estado atual do projeto '${name}' (arquivos, banco e .env)."
    confirm_destructive "$name" "Restaurar o backup '${point}' por cima do projeto '${name}'" || {
        print_warn "Restauração cancelada."
        return 0
    }

    print_step "Criando backup de segurança do estado atual antes de restaurar..."
    backup_project_by_name "$name" "pre_restore" 2

    project_conf_all "$name"
    local dir proj_dir linux_user
    dir="$(project_backups_dir "$name")"
    proj_dir="$(project_dir "$name")"
    linux_user="${PC_LINUX_USER:-proj_${name}}"

    add_step "Parando o serviço" systemctl stop "proj-${name}.service"

    if [[ -f "${dir}/db_${point}.sql.gz" && -n "${PC_DB_NAME:-}" ]]; then
        add_step "Restaurando banco de dados" pg_restore_project "$PC_DB_NAME" "$PC_DB_USER" "${dir}/db_${point}.sql.gz" \
            || print_warn "Falha ao restaurar o banco — verifique manualmente."
    else
        print_dim "Sem dump de banco nesse backup — pulando restauração de banco."
    fi

    if [[ -f "${dir}/files_${point}.tar.gz" ]]; then
        add_step "Restaurando arquivos (app/ + uploads/)" bash -c \
            "rm -rf '${proj_dir}/app' '${proj_dir}/uploads' && tar -xzf '${dir}/files_${point}.tar.gz' -C '${proj_dir}'" \
            || print_warn "Falha ao restaurar arquivos — verifique manualmente."
    fi

    if [[ -f "${dir}/env_${point}.bak" ]]; then
        cp "${dir}/env_${point}.bak" "$(project_env_file "$name")"
        chmod 600 "$(project_env_file "$name")"
    fi

    chown -R "${linux_user}:${linux_user}" "$proj_dir"

    add_step "Reiniciando o serviço" systemctl start "proj-${name}.service"
    sleep 1

    if systemctl is-active --quiet "proj-${name}.service"; then
        print_ok "Backup '${point}' restaurado com sucesso para '${name}'."
        log_action_user "OK" "Backup '${point}' restaurado para o projeto '${name}'."
    else
        print_err "O serviço não ficou ativo após a restauração. Últimas linhas do log:"
        journalctl -u "proj-${name}.service" -n 30 --no-pager 2>/dev/null | sed 's/^/    /'
    fi
}
