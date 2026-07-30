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

# --- Navegação em duas camadas -------------------------------------------------
# O menu principal só lista categorias (poucas opções, fácil de escanear);
# cada categoria abre sua própria tela com as ações de fato. Em qualquer
# nível, "0) Cancelar" volta um passo — no menu principal isso significa
# "Sair"; dentro de uma categoria, volta para o menu principal. Isso resolve
# o problema de um menu único gigante e sem hierarquia.
_menu_servidor() {
    while true; do
        clear 2>/dev/null || true
        print_header "SERVIDOR"
        _menu_status_line
        echo
        local choice
        select_from_menu choice "Servidor — o que deseja fazer?" \
            "Configurar Servidor (rodar uma vez por VPS/VM)" \
            "Atualizar o Server Manager" \
            || return 0
        case "$choice" in
            "Configurar Servidor (rodar uma vez por VPS/VM)") setup_server ;;
            "Atualizar o Server Manager")                     update_script ;;
        esac
        press_enter
    done
}

_menu_projetos() {
    while true; do
        clear 2>/dev/null || true
        print_header "PROJETOS"
        _menu_status_line
        echo
        local choice
        select_from_menu choice "Projetos — o que deseja fazer?" \
            "Adicionar Projeto" \
            "Atualizar Projeto" \
            "Remover Projeto" \
            "Reiniciar Projeto" \
            "Ver Status dos Projetos" \
            || return 0
        case "$choice" in
            "Adicionar Projeto")       add_project ;;
            "Atualizar Projeto")       update_project ;;
            "Remover Projeto")         remove_project ;;
            "Reiniciar Projeto")       restart_project ;;
            "Ver Status dos Projetos") show_status ;;
        esac
        press_enter
    done
}

_menu_manutencao() {
    while true; do
        clear 2>/dev/null || true
        print_header "MANUTENÇÃO"
        _menu_status_line
        echo
        local choice
        select_from_menu choice "Manutenção — o que deseja fazer?" \
            "Backup de Projeto" \
            "Restaurar Backup" \
            "Renovar SSL" \
            || return 0
        case "$choice" in
            "Backup de Projeto") backup_project ;;
            "Restaurar Backup")  restore_backup ;;
            "Renovar SSL")       renew_ssl ;;
        esac
        press_enter
    done
}

main_menu() {
    while true; do
        clear 2>/dev/null || true
        print_header "SERVER MANAGER"
        _menu_status_line
        echo

        local category
        # _handle_input_eof (lib/ui.sh) cuida de EOF/stdin fechado (ex.:
        # Ctrl+D) saindo de forma limpa, em vez de girar em loop.
        select_from_menu category "Menu principal" \
            "Servidor" \
            "Projetos" \
            "Manutenção" \
            "Logs e Diagnóstico" \
            || { print_ok "Até logo."; break; }

        case "$category" in
            "Servidor")           _menu_servidor ;;
            "Projetos")           _menu_projetos ;;
            "Manutenção")         _menu_manutencao ;;
            "Logs e Diagnóstico") view_logs; press_enter ;;
        esac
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
