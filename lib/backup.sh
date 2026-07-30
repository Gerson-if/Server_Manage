#!/usr/bin/env bash
# =============================================================================
# lib/backup.sh — Opção 7: Backup de Projeto
# =============================================================================
# backup_project_by_name() é a rotina "de baixo nível" reaproveitada tanto
# pelo menu interativo quanto pelo backup automático de segurança feito antes
# de "Atualizar Projeto" (lib/project_update.sh) e antes de "Remover Projeto"
# (lib/project_remove.sh).
if [[ -n "${SM_BACKUP_LOADED:-}" ]]; then
    return 0 2>/dev/null || exit 0
fi
SM_BACKUP_LOADED=1

SM_BACKUP_KEEP_DEFAULT=5

# rotate_backups <diretório> <padrão-glob> <quantidade-a-manter>
rotate_backups() {
    local dir="$1" pattern="$2" keep="$3"
    local -a files
    # shellcheck disable=SC2086  # $pattern precisa expandir como glob aqui
    mapfile -t files < <(cd "$dir" && ls -1t ${pattern} 2>/dev/null)
    local i
    for (( i = keep; i < ${#files[@]}; i++ )); do
        rm -f "${dir}/${files[$i]}"
    done
}

# backup_project_by_name <projeto> [rótulo] [manter]
# Cria: db_<ts>.sql.gz, files_<ts>.tar.gz (app+uploads, sem venv/node_modules),
# env_<ts>.bak — tudo dentro de backups/ do próprio projeto.
backup_project_by_name() {
    local name="$1" label="${2:-manual}" keep="${3:-$SM_BACKUP_KEEP_DEFAULT}"
    local ts backups_dir proj_dir
    ts="$(date '+%Y%m%d-%H%M%S')"
    backups_dir="$(project_backups_dir "$name")"
    proj_dir="$(project_dir "$name")"
    mkdir -p "$backups_dir"

    project_conf_all "$name"

    if [[ -n "${PC_DB_NAME:-}" ]]; then
        add_step "Backup do banco de dados (${PC_DB_NAME})" \
            pg_dump_project "$PC_DB_NAME" "${backups_dir}/db_${label}_${ts}.sql.gz" \
            || print_warn "Falha ao gerar o dump do banco — verifique se o projeto tem banco configurado."
    fi

    add_step "Backup dos arquivos (app/ + uploads/)" tar \
        --exclude="venv" --exclude="node_modules" --exclude="__pycache__" --exclude="*.pyc" \
        -czf "${backups_dir}/files_${label}_${ts}.tar.gz" -C "$proj_dir" app uploads \
        || print_warn "Falha ao gerar o backup de arquivos."

    if [[ -f "$(project_env_file "$name")" ]]; then
        cp "$(project_env_file "$name")" "${backups_dir}/env_${label}_${ts}.bak"
        chmod 600 "${backups_dir}/env_${label}_${ts}.bak"
    fi

    rotate_backups "$backups_dir" "db_${label}_*.sql.gz" "$keep"
    rotate_backups "$backups_dir" "files_${label}_*.tar.gz" "$keep"
    rotate_backups "$backups_dir" "env_${label}_*.bak" "$keep"

    print_ok "Backup de '${name}' concluído em ${backups_dir} (rótulo: ${label}, timestamp: ${ts})."
    log_action_user "OK" "Backup (${label}) criado para o projeto '${name}'."
}

backup_project() {
    print_header "BACKUP DE PROJETO"
    print_wizard_intro

    local projects
    mapfile -t projects < <(list_projects)
    if [[ ${#projects[@]} -eq 0 ]]; then
        print_warn "Nenhum projeto cadastrado."
        return 0
    fi

    local name
    select_from_menu name "Escolha o projeto para backup" "${projects[@]}" || return 0

    local keep
    ask_input keep "Quantos backups antigos manter por categoria" "$SM_BACKUP_KEEP_DEFAULT" _validate_keep_count || return 0

    backup_project_by_name "$name" "manual" "$keep"

    echo
    print_step "Backups disponíveis para '${name}':"
    local f size
    for f in "$(project_backups_dir "$name")"/*; do
        [[ -f "$f" ]] || continue
        size="$(du -h "$f" 2>/dev/null | cut -f1)"
        echo "  $(basename "$f") (${size})"
    done
}

_validate_keep_count() {
    [[ "$1" =~ ^[0-9]+$ ]] && (( $1 >= 1 )) && return 0
    print_warn "Informe um número inteiro maior que zero."
    return 1
}
