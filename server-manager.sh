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
export SM_REPO_URL="${SM_REPO_URL:-https://github.com/Gerson-if/Server_Manage.git}"
export SM_REPO_BRANCH="${SM_REPO_BRANCH:-main}"

# --- Carrega todos os módulos --------------------------------------------------
# Ordem quase não importa (funções só precisam existir até o momento em que
# são chamadas, não no momento em que o arquivo é lido) — mas seguimos uma
# ordem lógica de dependência crescente para facilitar leitura.
for _mod in ui logging system validation project_conf postgres nginx ssl \
            setup project_add project_update project_remove project_restart \
            project_status backup restore selfupdate logs; do
    # shellcheck source=/dev/null
    source "${SM_ROOT_DIR}/lib/${_mod}.sh"
done
unset _mod

# _menu_status_line: uma linha curta de contexto logo abaixo do cabeçalho —
# versão instalada, se o servidor já foi configurado e quantos projetos
# existem. Dá pro admin uma visão rápida do estado sem precisar entrar em
# nenhuma opção do menu.
_menu_status_line() {
    local version configured_txt count
    version="$(cat "${SM_ROOT_DIR}/VERSION" 2>/dev/null || echo '?')"
    if is_server_configured; then
        configured_txt="${C_GREEN}servidor configurado${C_RESET}"
    else
        configured_txt="${C_YELLOW}servidor NÃO configurado — rode a opção 1${C_RESET}"
    fi
    count="$(count_projects)"
    print_dim "v${version}  •  ${configured_txt}${C_DIM}  •  ${count} projeto(s) hospedado(s)${C_RESET}"
}

main_menu() {
    while true; do
        clear 2>/dev/null || true
        print_header "SERVER MANAGER"
        _menu_status_line
        echo

        print_section "SERVIDOR"
        print_menu_item "1" "Configurar Servidor"
        print_menu_item "10" "Atualizar o Server Manager"
        echo
        print_section "PROJETOS"
        print_menu_item "2" "Adicionar Projeto"
        print_menu_item "3" "Atualizar Projeto"
        print_menu_item "4" "Remover Projeto"
        print_menu_item "5" "Reiniciar Projeto"
        print_menu_item "6" "Ver Status dos Projetos"
        echo
        print_section "MANUTENÇÃO"
        print_menu_item "7" "Backup de Projeto"
        print_menu_item "8" "Restaurar Backup"
        print_menu_item "9" "Renovar SSL"
        print_menu_item "11" "Logs e Diagnóstico"
        echo
        print_menu_item "0" "Sair"
        echo

        local choice
        # _handle_input_eof (lib/ui.sh) cuida de EOF/stdin fechado (ex.:
        # Ctrl+D) saindo de forma limpa, em vez de girar em loop.
        read -r -p "Escolha uma opção: " choice || _handle_input_eof
        echo

        case "$choice" in
            1)  setup_server ;;
            2)  add_project ;;
            3)  update_project ;;
            4)  remove_project ;;
            5)  restart_project ;;
            6)  show_status ;;
            7)  backup_project ;;
            8)  restore_backup ;;
            9)  renew_ssl ;;
            10) update_script ;;
            11) view_logs ;;
            0)  print_ok "Até logo."; break ;;
            *)  print_warn "Opção inválida." ;;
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
