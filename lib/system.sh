#!/usr/bin/env bash
# =============================================================================
# lib/system.sh — checagens de ambiente, lockfile e o helper run_step
# =============================================================================
if [[ -n "${SM_SYSTEM_LOADED:-}" ]]; then
    return 0 2>/dev/null || exit 0
fi
SM_SYSTEM_LOADED=1

SM_LOCK_FILE="${SM_LOCK_FILE:-/var/run/server-manager.lock}"
SM_STATE_DIR="${SM_STATE_DIR:-/etc/server-manager}"
SM_SETUP_MARKER="${SM_STATE_DIR}/.configured"

# --- Git sempre não-interativo -------------------------------------------------
# NENHUM comando git rodado pelo server-manager (clone, pull, ls-remote, e a
# própria auto-atualização) pode ficar esperando o admin digitar usuário/senha
# ou confirmar uma chave SSH — isso é exatamente o que fazia "Adicionar
# Projeto"/"Atualizar Projeto" parecerem travados: a pergunta ficava presa no
# log redirecionado do spinner (invisível na tela) ou aparecia misturada com
# a animação do spinner, sem nenhuma instrução clara. Com isso, qualquer
# comando git que precisaria de credencial falha IMEDIATAMENTE com uma
# mensagem de erro legível, em vez de travar esperando para sempre.
export GIT_TERMINAL_PROMPT=0
export GIT_SSH_COMMAND="${GIT_SSH_COMMAND:-ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10}"

# --- Templating ----------------------------------------------------------------
# render_template <template> <destino> '<$VAR1 $VAR2 ...>'
# Usa `envsubst` restrito à lista de variáveis passada — assim placeholders
# nossos (${DOMAIN}, ${PORT}, ...) são substituídos, mas variáveis nativas do
# Nginx/systemd (ex.: $host, $remote_addr, $MAINPID) permanecem intactas.
render_template() {
    local tpl="$1" dest="$2" varlist="$3"
    if [[ ! -f "$tpl" ]]; then
        print_err "Template não encontrado: ${tpl}"
        return 1
    fi
    if ! command_exists envsubst; then
        print_err "'envsubst' não está instalado (pacote gettext-base)."
        return 1
    fi
    envsubst "$varlist" < "$tpl" > "$dest"
}

# --- Root / SO ---------------------------------------------------------------
require_root() {
    if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
        print_err "Este script precisa ser executado como root (use: sudo $0)."
        exit 1
    fi
}

# check_os_version: avisa se não for Ubuntu, mas só bloqueia se nem existir
# /etc/os-release (ambiente completamente desconhecido).
check_os_version() {
    if [[ ! -f /etc/os-release ]]; then
        print_err "Não foi possível identificar o sistema operacional (/etc/os-release ausente)."
        exit 1
    fi

    # shellcheck disable=SC1091
    source /etc/os-release

    if [[ "${ID:-}" != "ubuntu" ]]; then
        print_warn "Este script foi desenhado para Ubuntu Server. Sistema detectado: ${PRETTY_NAME:-desconhecido}."
        confirm_yes_no "Deseja continuar mesmo assim?" "N" || exit 1
        return
    fi

    local major="${VERSION_ID%%.*}"
    if [[ -n "$major" && "$major" -lt 22 ]]; then
        print_warn "Versão detectada: ${PRETTY_NAME}. O suporte oficial é Ubuntu 24.04 LTS (22.04 deve funcionar, versões mais antigas não são garantidas)."
        confirm_yes_no "Deseja continuar mesmo assim?" "N" || exit 1
    else
        print_dim "Sistema operacional: ${PRETTY_NAME}"
    fi
}

# --- Lockfile ------------------------------------------------------------------
# Evita duas execuções simultâneas do menu mexendo nos mesmos recursos
# (ex.: dois admins tentando adicionar/remover projetos ao mesmo tempo).
acquire_lock() {
    exec 9>"$SM_LOCK_FILE" 2>/dev/null || return 0
    if ! flock -n 9; then
        print_err "Outra instância do server-manager já está em execução."
        exit 1
    fi
}

release_lock() {
    flock -u 9 2>/dev/null || true
}

# --- run_step: wrapper padrão para etapas de instalação/configuração --------
# run_step <critico|opcional> "<descrição>" comando args...
# - critico: aborta o script inteiro se o comando falhar (com mensagem clara)
# - opcional: avisa e segue em frente
run_step() {
    local kind="$1" desc="$2"
    shift 2

    log_info "Executando: $desc"
    if spinner_run "$desc" "$@"; then
        log_ok "$desc"
        return 0
    fi

    log_error "Falhou: $desc"
    if [[ "$kind" == "critico" ]]; then
        print_err "Etapa crítica falhou: '${desc}'. Abortando para não deixar o servidor em estado inconsistente."
        release_lock
        exit 1
    else
        print_warn "Etapa opcional falhou: '${desc}'. Continuando mesmo assim."
        return 1
    fi
}

# add_step: como run_step, mas NUNCA mata o processo (nem em modo "crítico")
# — apenas retorna o exit code. Usada nos fluxos de projeto (adicionar,
# atualizar, backup...) onde uma falha deve abortar só aquela operação
# específica (com rollback, quando aplicável), não o menu inteiro.
add_step() {
    local desc="$1"
    shift
    log_info "Executando: $desc"
    if spinner_run "$desc" "$@"; then
        log_ok "$desc"
        return 0
    fi
    log_error "Falhou: $desc"
    return 1
}

# is_server_configured: true se "Configurar Servidor" já rodou com sucesso.
is_server_configured() {
    [[ -f "$SM_SETUP_MARKER" ]]
}

mark_server_configured() {
    mkdir -p "$SM_STATE_DIR"
    {
        echo "configured_at=$(date '+%Y-%m-%d %H:%M:%S')"
        echo "server_manager_version=$(cat "${SM_ROOT_DIR}/VERSION" 2>/dev/null || echo unknown)"
    } > "$SM_SETUP_MARKER"
}
