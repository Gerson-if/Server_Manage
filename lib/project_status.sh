#!/usr/bin/env bash
# =============================================================================
# lib/project_status.sh — Opção 6: Ver Status dos Projetos
# =============================================================================
if [[ -n "${SM_PROJECT_STATUS_LOADED:-}" ]]; then
    return 0 2>/dev/null || exit 0
fi
SM_PROJECT_STATUS_LOADED=1

_status_service_state() {
    local name="$1"
    systemctl is-active "proj-${name}.service" 2>/dev/null || echo "inexistente"
}

_status_memory_mb() {
    local name="$1" bytes
    bytes="$(systemctl show -p MemoryCurrent --value "proj-${name}.service" 2>/dev/null)"
    if [[ -z "$bytes" || "$bytes" == "[not set]" || "$bytes" == "18446744073709551615" ]]; then
        echo "-"
    else
        echo "$(( bytes / 1024 / 1024 ))MB"
    fi
}

_status_disk_usage() {
    local name="$1"
    du -sh "$(project_dir "$name")" 2>/dev/null | cut -f1
}

# _status_ssl_summary <projeto> <modo> <domínio>
# NÃO usa `echo`/command-substitution para o resultado — escreve em
# SM_LAST_SSL_SUMMARY e acumula avisos em SM_STATUS_SSL_WARNINGS. Isso é
# proposital: se fosse chamada via "$(...)" rodaria numa subshell e qualquer
# `array+=(...)` feito lá dentro se perderia ao voltar para o chamador.
_status_ssl_summary() {
    local name="$1" mode="$2" domain="$3" expiry days_left
    SM_LAST_SSL_SUMMARY="sem SSL"

    case "$mode" in
        letsencrypt)
            expiry="$(letsencrypt_expiry "$domain" 2>/dev/null)"
            if [[ -z "$expiry" ]]; then
                SM_LAST_SSL_SUMMARY="LE(?)"
                return
            fi
            days_left=$(( ($(date -d "$expiry" +%s) - $(date +%s)) / 86400 ))
            SM_LAST_SSL_SUMMARY="LE(${days_left}d)"
            (( days_left <= 14 )) && SM_STATUS_SSL_WARNINGS+=("${name}: certificado Let's Encrypt expira em ${days_left} dia(s)")
            ;;
        selfsigned)
            expiry="$(selfsigned_expiry "$name" 2>/dev/null)"
            if [[ -z "$expiry" ]]; then
                SM_LAST_SSL_SUMMARY="auto(?)"
                return
            fi
            days_left=$(( ($(date -d "$expiry" +%s) - $(date +%s)) / 86400 ))
            SM_LAST_SSL_SUMMARY="auto(${days_left}d)"
            (( days_left <= 14 )) && SM_STATUS_SSL_WARNINGS+=("${name}: certificado autoassinado expira em ${days_left} dia(s)")
            ;;
        externo)
            SM_LAST_SSL_SUMMARY="instalador próprio"
            ;;
        *)
            SM_LAST_SSL_SUMMARY="sem SSL"
            ;;
    esac
}

show_status() {
    print_header "STATUS DOS PROJETOS"

    local projects
    mapfile -t projects < <(list_projects)
    if [[ ${#projects[@]} -eq 0 ]]; then
        print_warn "Nenhum projeto cadastrado."
        return 0
    fi

    SM_STATUS_SSL_WARNINGS=()

    print_table_row "PROJETO" "DOMÍNIO/IP" "PORTA" "STATUS" "MEM" "DISCO" "SSL"
    print_table_row "-------" "-------" "-----" "------" "---" "-----" "---"

    local name state mem disk ssl_info domain_display
    for name in "${projects[@]}"; do
        project_conf_all "$name"
        state="$(_status_service_state "$name")"
        mem="$(_status_memory_mb "$name")"
        disk="$(_status_disk_usage "$name")"
        _status_ssl_summary "$name" "${PC_SSL_MODE:-none}" "${PC_DOMAIN:-}"
        ssl_info="$SM_LAST_SSL_SUMMARY"

        domain_display="${PC_DOMAIN:-?}"
        # Se o Nginx deste projeto está fixado num IP diferente do domínio
        # (ex.: domínio + IP fixo específico numa VPS multi-IP), mostra os
        # dois — evita confusão de "por que não responde no outro IP?".
        if [[ -n "${PC_BIND_IP:-}" && "$PC_BIND_IP" != "$PC_DOMAIN" ]]; then
            domain_display="${domain_display} (fixo: ${PC_BIND_IP})"
        fi

        print_table_row "$name" "$domain_display" "${PC_PORT:-?}" "$state" "$mem" "${disk:--}" "$ssl_info"
    done

    if [[ ${#SM_STATUS_SSL_WARNINGS[@]} -gt 0 ]]; then
        echo
        print_warn "Certificados que vão expirar em breve:"
        local w
        for w in "${SM_STATUS_SSL_WARNINGS[@]}"; do
            print_warn "  - $w"
        done
        print_dim "Use Manutenção → Renovar SSL para renovar."
    fi

    echo
    print_step "Recursos do host"
    check_disk_space / 0 || true
    check_memory 0 || true

    echo
    if confirm_yes_no "Ver pastas/arquivos completos de um projeto (onde está o código, venv, logs, .env)?" "N"; then
        local detail_name
        select_from_menu detail_name "Escolha o projeto" "${projects[@]}" || return 0
        _project_show_details "$detail_name"
    fi
}

# _project_show_details <projeto>: mostra todos os caminhos no disco de um
# projeto — pensado para responder "onde está o meu projeto configurado?" a
# qualquer momento, não só na hora de criar.
_project_show_details() {
    local name="$1"
    project_conf_all "$name"

    echo
    print_step "Detalhes de '${name}'"
    print_dim "Pasta do projeto (código):     $(project_app_dir "$name")"
    print_dim "Ambiente virtual (venv):       $(project_venv_dir "$name")"
    print_dim "Uploads:                       $(project_uploads_dir "$name")"
    print_dim "Logs (Gunicorn/Nginx):         $(project_logs_dir "$name")"
    print_dim "Backups:                       $(project_backups_dir "$name")"
    print_dim "Variáveis de ambiente (.env):  $(project_env_file "$name")"
    print_dim "Configuração do server-manager: $(project_conf_file "$name")"
    if [[ "${PC_OWN_INSTALLER:-no}" == "yes" ]]; then
        print_dim "Vhost do Nginx / serviço systemd: não configurados pelo server-manager (instalador próprio do projeto)"
    else
        print_dim "Vhost do Nginx:                /etc/nginx/sites-available/${name}.conf"
        print_dim "Serviço systemd:               proj-${name} (systemctl status proj-${name})"
    fi
    if [[ -n "${PC_DB_NAME:-}" ]]; then
        print_dim "Banco de dados:                ${PC_DB_NAME} (usuário: ${PC_DB_USER:-?})"
    fi
    if [[ -n "${PC_USE_GIT:-}" && "$PC_USE_GIT" == "yes" ]]; then
        print_dim "Repositório Git:               ${PC_REPO_URL:-?} (branch: ${PC_BRANCH:-?})"
    fi
    if [[ "${PC_OWN_INSTALLER:-no}" == "yes" ]]; then
        echo
        print_warn "Este projeto usa instalador/deploy próprio — o server-manager só criou o usuário Linux, a pasta e clonou o código. Venv, banco, systemd, Nginx e SSL (se existirem) foram configurados pelo instalador do próprio projeto, possivelmente fora desta pasta."
    fi
}
