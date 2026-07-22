#!/usr/bin/env bash
# =============================================================================
# lib/postgres.sh — banco e usuário PostgreSQL isolados por projeto
# =============================================================================
# Cada projeto tem seu próprio banco + usuário (isolamento lógico dentro da
# instância compartilhada do PostgreSQL — não faz sentido rodar um Postgres
# por projeto numa VPS única). Todas as operações rodam via `sudo -u postgres`.
if [[ -n "${SM_POSTGRES_LOADED:-}" ]]; then
    return 0 2>/dev/null || exit 0
fi
SM_POSTGRES_LOADED=1

_pg_psql() {
    sudo -u postgres psql -v ON_ERROR_STOP=1 -qtA "$@"
}

pg_role_exists() {
    local role="$1"
    local out
    out="$(_pg_psql -c "SELECT 1 FROM pg_roles WHERE rolname='${role}';" 2>/dev/null)"
    [[ "$out" == "1" ]]
}

pg_database_exists() {
    local db="$1"
    local out
    out="$(_pg_psql -c "SELECT 1 FROM pg_database WHERE datname='${db}';" 2>/dev/null)"
    [[ "$out" == "1" ]]
}

# sanitize_pg_identifier: nomes de projeto podem ter '-', Postgres não aceita
# sem aspas — convertemos para '_' e garantimos que comece com letra.
sanitize_pg_identifier() {
    local raw="$1" clean
    clean="$(echo "$raw" | tr '-' '_' | tr -cd 'a-z0-9_')"
    [[ "$clean" =~ ^[0-9] ]] && clean="p_${clean}"
    echo "$clean"
}

generate_db_password() {
    openssl rand -base64 24 | tr -d '/+=\n' | cut -c1-32
}

# create_project_database <db_name> <db_user> <db_password>
# Assume que o chamador já verificou que db_name/db_user não existem (ou
# decidiu recriar). Concede todos os privilégios necessários e nada além
# disso — o usuário só enxerga o próprio banco.
create_project_database() {
    local db_name="$1" db_user="$2" db_password="$3"

    _pg_psql -c "CREATE ROLE ${db_user} WITH LOGIN PASSWORD '${db_password}';"
    _pg_psql -c "CREATE DATABASE ${db_name} OWNER ${db_user};"
    _pg_psql -c "REVOKE ALL ON DATABASE ${db_name} FROM PUBLIC;"
    _pg_psql -c "GRANT ALL PRIVILEGES ON DATABASE ${db_name} TO ${db_user};"
}

drop_project_database() {
    local db_name="$1" db_user="$2"

    if pg_database_exists "$db_name"; then
        # encerra conexões ativas antes de dropar
        _pg_psql -c "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname='${db_name}';" >/dev/null 2>&1 || true
        _pg_psql -c "DROP DATABASE IF EXISTS ${db_name};"
    fi
    if pg_role_exists "$db_user"; then
        _pg_psql -c "DROP ROLE IF EXISTS ${db_user};"
    fi
}

# pg_dump_project <db_name> <destino.sql.gz>
pg_dump_project() {
    local db_name="$1" dest="$2"
    sudo -u postgres pg_dump "$db_name" | gzip > "$dest"
}

# pg_restore_project <db_name> <db_user> <origem.sql.gz>
# Recria o banco do zero a partir de um dump antes de restaurar.
pg_restore_project() {
    local db_name="$1" db_user="$2" src="$3"

    _pg_psql -c "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname='${db_name}';" >/dev/null 2>&1 || true
    _pg_psql -c "DROP DATABASE IF EXISTS ${db_name};"
    _pg_psql -c "CREATE DATABASE ${db_name} OWNER ${db_user};"
    gunzip -c "$src" | sudo -u postgres psql -q "$db_name"
}
