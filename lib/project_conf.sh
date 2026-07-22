#!/usr/bin/env bash
# =============================================================================
# lib/project_conf.sh — metadados de cada projeto (.project.conf)
# =============================================================================
# .project.conf é a única fonte de verdade sobre o que o server-manager sabe
# de um projeto (domínio, porta, modo SSL, git, banco, usuário Linux...).
# Não existe registro central: a lista de projetos é sempre obtida escaneando
# $SM_PROJECTS_DIR/*/.project.conf. Isso evita dessincronia se alguém mexer
# manualmente nas pastas.
if [[ -n "${SM_PROJECT_CONF_LOADED:-}" ]]; then
    return 0 2>/dev/null || exit 0
fi
SM_PROJECT_CONF_LOADED=1

SM_PROJECTS_DIR="${SM_PROJECTS_DIR:-/srv/projects}"

project_dir()          { echo "${SM_PROJECTS_DIR}/$1"; }
project_app_dir()      { echo "${SM_PROJECTS_DIR}/$1/app"; }
project_venv_dir()     { echo "${SM_PROJECTS_DIR}/$1/venv"; }
project_uploads_dir()  { echo "${SM_PROJECTS_DIR}/$1/uploads"; }
project_logs_dir()     { echo "${SM_PROJECTS_DIR}/$1/logs"; }
project_backups_dir()  { echo "${SM_PROJECTS_DIR}/$1/backups"; }
project_env_file()     { echo "${SM_PROJECTS_DIR}/$1/.env"; }
project_conf_file()    { echo "${SM_PROJECTS_DIR}/$1/.project.conf"; }

project_exists() {
    [[ -d "$(project_dir "$1")" ]]
}

# list_projects: imprime um nome de projeto por linha (ordem alfabética).
list_projects() {
    local conf
    shopt -s nullglob
    for conf in "${SM_PROJECTS_DIR}"/*/.project.conf; do
        basename "$(dirname "$conf")"
    done | sort
    shopt -u nullglob
}

count_projects() {
    list_projects | grep -c . || true
}

# project_conf_set <projeto> <chave> <valor>
# Cria o arquivo se não existir; substitui a chave se já existir; senão anexa.
project_conf_set() {
    local name="$1" key="$2" value="$3"
    local file
    file="$(project_conf_file "$name")"
    mkdir -p "$(dirname "$file")"
    touch "$file"

    local quoted
    printf -v quoted '%q' "$value"

    if grep -q "^${key}=" "$file" 2>/dev/null; then
        # usa um delimitador improvável de aparecer no valor para o sed
        local tmp
        tmp="$(mktemp)"
        awk -v key="$key" -v val="${key}=${quoted}" '
            $0 ~ "^" key "=" { print val; next }
            { print }
        ' "$file" > "$tmp" && mv "$tmp" "$file"
    else
        echo "${key}=${quoted}" >> "$file"
    fi
    chmod 600 "$file"
}

# project_conf_get <projeto> <chave> — imprime o valor (vazio se não existir).
project_conf_get() {
    local name="$1" key="$2" file line value
    file="$(project_conf_file "$name")"
    [[ -f "$file" ]] || return 0
    line="$(grep "^${key}=" "$file" 2>/dev/null | tail -n1)"
    [[ -z "$line" ]] && return 0
    value="${line#*=}"
    # desfaz o quoting feito por %q
    eval "printf '%s' $value"
}

# project_conf_all: carrega todas as chaves de um projeto como variáveis no
# shell atual, prefixadas com PC_ (ex.: PC_DOMAIN, PC_PORT). Uso:
#   project_conf_all "meuprojeto"; echo "$PC_DOMAIN"
project_conf_all() {
    local name="$1" file line key value
    file="$(project_conf_file "$name")"

    # limpa variáveis PC_* de uma leitura anterior
    for v in ${!PC_@}; do unset "$v"; done

    [[ -f "$file" ]] || return 1
    while IFS='=' read -r key value; do
        [[ -z "$key" || "$key" == \#* ]] && continue
        eval "printf -v 'PC_${key}' '%s' $value"
    done < "$file"
}

# project_summary_line <projeto>: usada pelas telas de seleção.
project_summary_line() {
    local name="$1"
    project_conf_all "$name"
    printf '%s (domínio: %s, porta: %s)' "$name" "${PC_DOMAIN:-?}" "${PC_PORT:-?}"
}
