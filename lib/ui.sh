#!/usr/bin/env bash
# =============================================================================
# lib/ui.sh — camada de interface: cores, prompts, spinner, tabelas
# =============================================================================
# Nenhuma função aqui toca no sistema (sem apt/systemctl/etc.) — só entrada e
# saída para o usuário. Isso é o que faz o menu parecer "bonito" sem espalhar
# escape codes por todos os outros módulos.

# Evita redefinir se o arquivo for carregado mais de uma vez.
if [[ -n "${SM_UI_LOADED:-}" ]]; then
    return 0 2>/dev/null || exit 0
fi
SM_UI_LOADED=1

# --- Cores (desativadas automaticamente se a saída não for um terminal) ----
if [[ -t 1 ]]; then
    C_RESET=$'\033[0m'
    C_BOLD=$'\033[1m'
    C_DIM=$'\033[2m'
    C_RED=$'\033[31m'
    C_GREEN=$'\033[32m'
    C_YELLOW=$'\033[33m'
    C_BLUE=$'\033[34m'
    C_MAGENTA=$'\033[35m'
    C_CYAN=$'\033[36m'
    C_WHITE_B=$'\033[97m'
else
    C_RESET=""; C_BOLD=""; C_DIM=""; C_RED=""; C_GREEN=""
    C_YELLOW=""; C_BLUE=""; C_MAGENTA=""; C_CYAN=""; C_WHITE_B=""
fi

# --- Caracteres de desenho de caixa (com fallback ASCII) --------------------
_ui_utf8_ok() {
    local cm
    cm="$(locale charmap 2>/dev/null || true)"
    [[ "$cm" =~ ^[Uu][Tt][Ff]-?8$ ]] && return 0
    [[ "${LC_ALL:-}${LANG:-}" == *UTF-8* || "${LC_ALL:-}${LANG:-}" == *utf8* ]] && return 0
    return 1
}
if _ui_utf8_ok; then
    C_BOX_H="═"; C_BOX_V="║"; C_BOX_TL="╔"; C_BOX_TR="╗"; C_BOX_BL="╚"; C_BOX_BR="╝"; C_BOX_T="┃"
else
    C_BOX_H="="; C_BOX_V="|"; C_BOX_TL="+"; C_BOX_TR="+"; C_BOX_BL="+"; C_BOX_BR="+"; C_BOX_T="|"
fi

# _repeat_char <caractere> <quantidade>: monta uma string repetindo o
# caractere N vezes — usado para desenhar as bordas da caixa do cabeçalho.
_repeat_char() {
    local char="$1" count="$2" out
    (( count <= 0 )) && { echo ""; return; }
    printf -v out '%*s' "$count" ''
    echo "${out// /$char}"
}

# --- Mensagens padronizadas -------------------------------------------------
# print_header "<título>": desenha uma caixa centralizada. A largura se
# ajusta ao título (com um mínimo de 41 colunas) para não quebrar em nomes
# de tela mais longos.
print_header() {
    local title="$1" width=41
    local tlen=${#title}
    (( tlen + 4 > width )) && width=$(( tlen + 4 ))

    local pad_total=$(( width - tlen )) pad_left pad_right
    pad_left=$(( pad_total / 2 ))
    pad_right=$(( pad_total - pad_left ))

    local border top mid
    border="$(_repeat_char "$C_BOX_H" "$width")"
    top="${C_BOX_TL}${border}${C_BOX_TR}"
    mid="${C_BOX_V}$(printf '%*s' "$pad_left" '')${title}$(printf '%*s' "$pad_right" '')${C_BOX_V}"
    local bottom="${C_BOX_BL}${border}${C_BOX_BR}"

    echo
    echo "${C_CYAN}${C_BOLD}${top}${C_RESET}"
    echo "${C_CYAN}${C_BOLD}${mid}${C_RESET}"
    echo "${C_CYAN}${C_BOLD}${bottom}${C_RESET}"
}

# print_section "<título>": um separador leve para agrupar itens de menu
# (ex.: "SERVIDOR", "PROJETOS", "MANUTENÇÃO") sem o peso visual de uma caixa.
print_section() {
    echo "${C_DIM}${C_BOX_T} ${C_BOLD}${C_WHITE_B}$1${C_RESET}"
}

# print_menu_item <opção> "<descrição>" — número destacado, alinhado.
print_menu_item() {
    printf '  %s%s%2s%s %s-%s %s\n' \
        "$C_CYAN" "$C_BOLD" "$1" "$C_RESET" "$C_DIM" "$C_RESET" "$2"
}

print_ok()    { echo "${C_GREEN}✔ $*${C_RESET}"; }
print_err()   { echo "${C_RED}✘ $*${C_RESET}" >&2; }
print_warn()  { echo "${C_YELLOW}⚠ $*${C_RESET}"; }
print_info()  { echo "${C_BLUE}ℹ $*${C_RESET}"; }
print_step()  { echo "${C_MAGENTA}➜ $*${C_RESET}"; }
print_dim()   { echo "${C_DIM}$*${C_RESET}"; }

press_enter() {
    echo
    read -r -p "Pressione Enter para continuar..." _ || _handle_input_eof
}

# _handle_input_eof: chamada quando `read` encontra EOF no stdin (Ctrl+D,
# pipe fechado etc.) no meio de qualquer prompt interativo. Sem isso, os
# loops `while true` acima ficariam girando indefinidamente com `read`
# retornando vazio a cada iteração. Encerra o programa de forma limpa,
# liberando o lockfile se ele já tiver sido adquirido.
_handle_input_eof() {
    echo
    print_warn "Entrada padrão encerrada. Encerrando o server-manager."
    command -v release_lock >/dev/null 2>&1 && release_lock
    exit 0
}

# --- Entrada com validação ---------------------------------------------------
# ask_input <variável-destino> "<prompt>" [valor-default] [validator_fn]
# validator_fn deve ser o nome de uma função que recebe o valor como $1 e
# retorna 0 se válido, 1 se inválido (imprimindo o motivo por conta própria).
#
# Nota sobre EOF: se o stdin fechar no meio de qualquer prompt (Ctrl+D, pipe
# encerrado etc.), todo `read` aqui passa a falhar imediatamente e sem
# bloquear — sem tratamento isso viraria um loop infinito imprimindo "campo
# em branco"/"opção inválida". Por isso cada `while true` abaixo verifica o
# retorno do `read` e chama `_handle_input_eof` (definida mais abaixo), que
# encerra o programa de forma limpa.
ask_input() {
    local __var="$1" prompt="$2" default="${3:-}" validator="${4:-}"
    local value
    while true; do
        if [[ -n "$default" ]]; then
            read -r -p "${C_BOLD}${prompt}${C_RESET} [${default}]: " value || _handle_input_eof
            value="${value:-$default}"
        else
            read -r -p "${C_BOLD}${prompt}${C_RESET}: " value || _handle_input_eof
        fi

        if [[ -z "$value" ]]; then
            print_warn "Este campo não pode ficar em branco."
            continue
        fi

        if [[ -n "$validator" ]]; then
            if "$validator" "$value"; then
                printf -v "$__var" '%s' "$value"
                return 0
            fi
            # o validador já imprimiu o motivo da falha
            continue
        fi

        printf -v "$__var" '%s' "$value"
        return 0
    done
}

# ask_secret: como ask_input, mas não ecoa o que é digitado (senhas).
ask_secret() {
    local __var="$1" prompt="$2"
    local value
    read -r -s -p "${C_BOLD}${prompt}${C_RESET}: " value || _handle_input_eof
    echo
    printf -v "$__var" '%s' "$value"
}

# confirm_yes_no "<pergunta>" [default: S|N]
# retorna 0 (verdadeiro) para sim, 1 para não.
confirm_yes_no() {
    local prompt="$1" default="${2:-N}" answer hint
    if [[ "$default" == "S" ]]; then
        hint="S/n"
    else
        hint="s/N"
    fi
    read -r -p "${C_BOLD}${prompt}${C_RESET} [${hint}]: " answer || _handle_input_eof
    answer="${answer:-$default}"
    case "$answer" in
        [Ss]|[Ss][Ii][Mm]|[Yy]|[Yy][Ee][Ss]) return 0 ;;
        *) return 1 ;;
    esac
}

# confirm_destructive: exige que o usuário digite exatamente uma palavra
# (normalmente o nome do projeto) para confirmar uma ação destrutiva.
confirm_destructive() {
    local expected="$1" prompt="$2" typed
    print_warn "Esta ação é destrutiva e não pode ser desfeita."
    read -r -p "${C_BOLD}${prompt} (digite \"${expected}\" para confirmar)${C_RESET}: " typed || _handle_input_eof
    [[ "$typed" == "$expected" ]]
}

# --- Menu de seleção simples -------------------------------------------------
# select_from_menu <variável-destino> "<título>" opção1 opção2 ...
# retorna 1 se o usuário cancelar (0 ou vazio).
select_from_menu() {
    local __var="$1" title="$2"
    shift 2
    local opts=("$@")
    if [[ ${#opts[@]} -eq 0 ]]; then
        print_warn "Nenhuma opção disponível."
        return 1
    fi
    echo "${C_BOLD}${title}${C_RESET}"
    local i
    for i in "${!opts[@]}"; do
        printf '  %d) %s\n' "$((i+1))" "${opts[$i]}"
    done
    printf '  0) Cancelar\n'
    local choice
    while true; do
        read -r -p "Escolha uma opção: " choice || _handle_input_eof
        if [[ "$choice" == "0" ]]; then
            return 1
        elif [[ "$choice" =~ ^[0-9]+$ ]] && (( choice >= 1 && choice <= ${#opts[@]} )); then
            printf -v "$__var" '%s' "${opts[$((choice-1))]}"
            return 0
        fi
        print_warn "Opção inválida."
    done
}

# --- Spinner / progresso -----------------------------------------------------
# spinner_run "<descrição>" comando args...
# Roda o comando em background, mostra um spinner enquanto ele executa, e
# retorna o exit code real do comando (não engole falhas).
spinner_run() {
    local desc="$1"
    shift
    local logfile
    logfile="$(mktemp)"

    "$@" >"$logfile" 2>&1 &
    local pid=$!
    local frames='|/-\'
    local i=0

    if [[ -t 1 ]]; then
        while kill -0 "$pid" 2>/dev/null; do
            local frame="${frames:i++%${#frames}:1}"
            printf '\r%s%s%s %s' "$C_CYAN" "$frame" "$C_RESET" "$desc"
            sleep 0.15
        done
    fi
    wait "$pid"
    local rc=$?

    if [[ $rc -eq 0 ]]; then
        printf '\r'
        print_ok "$desc"
    else
        printf '\r'
        print_err "$desc (falhou, código $rc)"
        echo "${C_DIM}--- saída do comando ---${C_RESET}"
        sed 's/^/    /' "$logfile"
        echo "${C_DIM}------------------------${C_RESET}"
    fi

    rm -f "$logfile"
    return $rc
}

# progress_bar <atual> <total> [largura]
progress_bar() {
    local current="$1" total="$2" width="${3:-30}"
    (( total <= 0 )) && total=1
    local filled=$(( current * width / total ))
    (( filled > width )) && filled=$width
    local empty=$(( width - filled ))
    printf '\r['
    printf '%0.s#' $(seq 1 "$filled") 2>/dev/null
    printf '%0.s.' $(seq 1 "$empty") 2>/dev/null
    printf '] %d/%d' "$current" "$total"
}

# --- Tabela simples -----------------------------------------------------------
# print_table_row <largura-coluna-1> <col1> <col2> <col3> ...
# Usada por project_status.sh para alinhar colunas sem depender de `column`.
print_table_row() {
    printf '%-18s %-28s %-8s %-12s %-10s %-10s %-6s\n' "$@"
}
