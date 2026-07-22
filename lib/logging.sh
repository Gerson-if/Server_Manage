#!/usr/bin/env bash
# =============================================================================
# lib/logging.sh — log central de ações do server-manager
# =============================================================================
if [[ -n "${SM_LOGGING_LOADED:-}" ]]; then
    return 0 2>/dev/null || exit 0
fi
SM_LOGGING_LOADED=1

SM_LOG_DIR="${SM_LOG_DIR:-/var/log/server-manager}"
SM_LOG_FILE="${SM_LOG_DIR}/server-manager.log"

# Garante que o diretório de log existe. Chamado de forma preguiçosa (na
# primeira escrita) para não exigir root só para carregar o módulo.
_ensure_log_dir() {
    if [[ ! -d "$SM_LOG_DIR" ]]; then
        mkdir -p "$SM_LOG_DIR" 2>/dev/null || true
    fi
}

# log_action <nível> <mensagem...>
# níveis: INFO, WARN, ERROR, OK
log_action() {
    local level="$1"
    shift
    local msg="$*"
    local ts
    ts="$(date '+%Y-%m-%d %H:%M:%S')"

    _ensure_log_dir
    if [[ -w "$SM_LOG_DIR" || -w "$SM_LOG_FILE" ]] 2>/dev/null; then
        echo "[${ts}] [${level}] ${msg}" >> "$SM_LOG_FILE" 2>/dev/null || true
    fi
}

log_info()  { log_action "INFO"  "$*"; }
log_warn()  { log_action "WARN"  "$*"; }
log_error() { log_action "ERROR" "$*"; }
log_ok()    { log_action "OK"    "$*"; }

# log_action_user: registra também quem/qual sessão disparou a ação
# (útil quando mais de uma pessoa administra a mesma VPS).
log_action_user() {
    local level="$1"
    shift
    log_action "$level" "[user=${SUDO_USER:-${USER:-root}}] $*"
}
