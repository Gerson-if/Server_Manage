#!/usr/bin/env bash
# =============================================================================
# lib/ssl.sh — Let's Encrypt, certificado autoassinado, ou nenhum
# =============================================================================
if [[ -n "${SM_SSL_LOADED:-}" ]]; then
    return 0 2>/dev/null || exit 0
fi
SM_SSL_LOADED=1

SM_SELFSIGNED_DIR="/etc/ssl/projects"

selfsigned_cert_path() { echo "${SM_SELFSIGNED_DIR}/$1/fullchain.pem"; }
selfsigned_key_path()  { echo "${SM_SELFSIGNED_DIR}/$1/privkey.pem"; }

# issue_letsencrypt <domain> <email>
# Pressupõe que o vhost HTTP (porta 80) já está publicado e recarregado, e
# que o DNS do domínio já foi validado (check_domain_dns) — quem chama essa
# função decide se segue mesmo com o aviso de DNS.
issue_letsencrypt() {
    local domain="$1" email="$2"
    local email_arg=(--email "$email")
    [[ -z "$email" ]] && email_arg=(--register-unsafely-without-email)

    certbot --nginx \
        -d "$domain" -d "www.${domain}" \
        --non-interactive --agree-tos --redirect \
        "${email_arg[@]}"
}

renew_letsencrypt_all() {
    certbot renew --quiet
}

renew_letsencrypt_one() {
    local domain="$1"
    certbot certonly --nginx --cert-name "$domain" --force-renewal --non-interactive
}

remove_letsencrypt() {
    local domain="$1"
    certbot delete --cert-name "$domain" --non-interactive 2>/dev/null || true
}

# list_letsencrypt_expiry <domain>: imprime a data de expiração (ou vazio).
letsencrypt_expiry() {
    local domain="$1"
    local certfile="/etc/letsencrypt/live/${domain}/fullchain.pem"
    [[ -f "$certfile" ]] || return 1
    openssl x509 -enddate -noout -in "$certfile" 2>/dev/null | cut -d= -f2
}

# generate_selfsigned_cert <projeto> <domínio-ou-ip>: certificado válido por
# ~2 anos. O subjectAltName é montado corretamente conforme o valor seja um
# domínio (DNS:dominio,DNS:www.dominio) ou um IP puro (IP:x.x.x.x) — clientes
# modernos (navegadores, curl) validam pelo SAN, não pelo CN.
generate_selfsigned_cert() {
    local name="$1" target="$2" dir san
    dir="${SM_SELFSIGNED_DIR}/${name}"
    mkdir -p "$dir"
    chmod 700 "$dir"

    if is_ip_address "$target"; then
        san="subjectAltName=IP:${target}"
    else
        san="subjectAltName=DNS:${target},DNS:www.${target}"
    fi

    openssl req -x509 -nodes -newkey rsa:2048 \
        -keyout "$(selfsigned_key_path "$name")" \
        -out "$(selfsigned_cert_path "$name")" \
        -days 825 \
        -subj "/CN=${target}" \
        -addext "$san" \
        2>/dev/null
}

selfsigned_expiry() {
    local name="$1" certfile
    certfile="$(selfsigned_cert_path "$name")"
    [[ -f "$certfile" ]] || return 1
    openssl x509 -enddate -noout -in "$certfile" 2>/dev/null | cut -d= -f2
}

remove_selfsigned_cert() {
    local name="$1"
    rm -rf "${SM_SELFSIGNED_DIR:?}/${name}"
}

# --- Opção 9: Renovar SSL (menu interativo) ----------------------------------
renew_ssl() {
    print_header "RENOVAR SSL"

    local projects
    mapfile -t projects < <(list_projects)
    if [[ ${#projects[@]} -eq 0 ]]; then
        print_warn "Nenhum projeto cadastrado."
        return 0
    fi

    local name le_projects=() self_projects=()
    for name in "${projects[@]}"; do
        project_conf_all "$name"
        case "${PC_SSL_MODE:-none}" in
            letsencrypt) le_projects+=("$name") ;;
            selfsigned)  self_projects+=("$name") ;;
        esac
    done

    if [[ ${#le_projects[@]} -eq 0 && ${#self_projects[@]} -eq 0 ]]; then
        print_warn "Nenhum projeto está configurado com SSL (Let's Encrypt ou autoassinado)."
        return 0
    fi

    print_dim "Let's Encrypt: ${#le_projects[@]} projeto(s)   Autoassinado: ${#self_projects[@]} projeto(s)"

    local action
    select_from_menu action "O que deseja fazer?" \
        "Renovar todos os certificados Let's Encrypt" \
        "Forçar renovação de um domínio Let's Encrypt específico" \
        "Regenerar um certificado autoassinado específico" \
        || return 0

    case "$action" in
        "Renovar todos os certificados Let's Encrypt")
            if [[ ${#le_projects[@]} -eq 0 ]]; then
                print_warn "Nenhum projeto usa Let's Encrypt."
                return 0
            fi
            add_step "Renovando certificados (certbot renew)" renew_letsencrypt_all
            add_step "Recarregando o Nginx" test_and_reload_nginx
            for name in "${le_projects[@]}"; do
                project_conf_all "$name"
                print_dim "  ${name} (${PC_DOMAIN}): expira em $(letsencrypt_expiry "${PC_DOMAIN}")"
            done
            ;;
        "Forçar renovação de um domínio Let's Encrypt específico")
            if [[ ${#le_projects[@]} -eq 0 ]]; then
                print_warn "Nenhum projeto usa Let's Encrypt."
                return 0
            fi
            select_from_menu name "Escolha o projeto" "${le_projects[@]}" || return 0
            project_conf_all "$name"
            add_step "Forçando renovação de ${PC_DOMAIN}" renew_letsencrypt_one "$PC_DOMAIN" \
                || { print_err "Falha ao renovar. Confirme se o DNS ainda aponta para este servidor."; return 1; }
            test_and_reload_nginx
            print_ok "Novo vencimento: $(letsencrypt_expiry "$PC_DOMAIN")"
            ;;
        "Regenerar um certificado autoassinado específico")
            if [[ ${#self_projects[@]} -eq 0 ]]; then
                print_warn "Nenhum projeto usa certificado autoassinado."
                return 0
            fi
            select_from_menu name "Escolha o projeto" "${self_projects[@]}" || return 0
            project_conf_all "$name"
            add_step "Gerando novo certificado autoassinado" generate_selfsigned_cert "$name" "$PC_DOMAIN" \
                || return 1
            test_and_reload_nginx
            print_ok "Novo vencimento: $(selfsigned_expiry "$name")"
            ;;
    esac

    log_action_user "OK" "Ação de SSL executada: ${action}"
}
