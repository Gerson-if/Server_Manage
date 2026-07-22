#!/usr/bin/env bash
# =============================================================================
# server-manager.sh — ponto de entrada único do gerenciador de hospedagem
# =============================================================================
# Este arquivo só resolve o próprio caminho, carrega os módulos de lib/ e
# desenha o menu. Toda a lógica de verdade vive em lib/*.sh — veja o README.md
# para a arquitetura completa do projeto.
set -uo pipefail

# Resolve o diretório real do script mesmo se chamado via symlink
# (é assim que install.sh consegue criar /usr/local/bin/server-manager).
_resolve_root_dir() {
    local src="${BASH_SOURCE[0]}"
    while [[ -L "$src" ]]; do
        local dir
        dir="$(cd -P "$(dirname "$src")" && pwd)"
        src="$(readlink "$src")"
        [[ "$src" != /* ]] && src="${dir}/${src}"
    done
    cd -P "$(dirname "$src")" && pwd
}
SM_ROOT_DIR="$(_resolve_root_dir)"
export SM_ROOT_DIR

# --- Configuração global (pode ser sobrescrita por variáveis de ambiente) ---
export SM_PROJECTS_DIR="${SM_PROJECTS_DIR:-/srv/projects}"
export SM_LOG_DIR="${SM_LOG_DIR:-/var/log/server-manager}"
export SM_STATE_DIR="${SM_STATE_DIR:-/etc/server-manager}"
export SM_LOCK_FILE="${SM_LOCK_FILE:-/var/run/server-manager.lock}"

# --- Carrega todos os módulos --------------------------------------------------
# Ordem quase não importa (funções só precisam existir até o momento em que
# são chamadas, não no momento em que o arquivo é lido) — mas seguimos uma
# ordem lógica de dependência crescente para facilitar leitura.
for _mod in ui logging system validation project_conf postgres nginx ssl \
            setup project_add project_update project_remove project_restart \
            project_status backup restore; do
    # shellcheck source=/dev/null
    source "${SM_ROOT_DIR}/lib/${_mod}.sh"
done
unset _mod

main_menu() {
    while true; do
        clear 2>/dev/null || true
        print_header "SERVER MANAGER"
        echo
        echo "  1 - Configurar Servidor"
        echo "  2 - Adicionar Projeto"
        echo "  3 - Atualizar Projeto"
        echo "  4 - Remover Projeto"
        echo "  5 - Reiniciar Projeto"
        echo "  6 - Ver Status dos Projetos"
        echo "  7 - Backup de Projeto"
        echo "  8 - Restaurar Backup"
        echo "  9 - Renovar SSL"
        echo "  0 - Sair"
        echo

        local choice
        # _handle_input_eof (lib/ui.sh) cuida de EOF/stdin fechado (ex.:
        # Ctrl+D) saindo de forma limpa, em vez de girar em loop.
        read -r -p "Escolha uma opção: " choice || _handle_input_eof
        echo

        case "$choice" in
            1) setup_server ;;
            2) add_project ;;
            3) update_project ;;
            4) remove_project ;;
            5) restart_project ;;
            6) show_status ;;
            7) backup_project ;;
            8) restore_backup ;;
            9) renew_ssl ;;
            0) print_ok "Até logo."; break ;;
            *) print_warn "Opção inválida." ;;
        esac

        press_enter
    done
}

main() {
    require_root
    check_os_version
    acquire_lock
    trap release_lock EXIT

    log_action_user "INFO" "server-manager iniciado (versão $(cat "${SM_ROOT_DIR}/VERSION" 2>/dev/null || echo '?'))."
    main_menu
}

main "$@"
