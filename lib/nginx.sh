#!/usr/bin/env bash
# =============================================================================
# lib/nginx.sh — virtual host por projeto, gerado a partir de templates
# =============================================================================
if [[ -n "${SM_NGINX_LOADED:-}" ]]; then
    return 0 2>/dev/null || exit 0
fi
SM_NGINX_LOADED=1

SM_NGINX_AVAILABLE_DIR="/etc/nginx/sites-available"
SM_NGINX_ENABLED_DIR="/etc/nginx/sites-enabled"

nginx_vhost_available_path() { echo "${SM_NGINX_AVAILABLE_DIR}/$1.conf"; }
nginx_vhost_enabled_path()   { echo "${SM_NGINX_ENABLED_DIR}/$1.conf"; }

# generate_nginx_vhost <projeto> <ssl_mode> <server_names> <port> <app_dir> <log_dir> [ssl_cert] [ssl_key] [bind_ip]
# ssl_mode: letsencrypt | selfsigned | none
# <server_names> é a string pronta para a diretiva `server_name` do Nginx —
# "dominio.com www.dominio.com" no modo domínio, ou só o IP no modo IP (sem
# "www.", já que não faz sentido para um IP puro).
# <bind_ip> (opcional): quando informado, o Nginx escuta SÓ nesse IP em vez
# de todas as interfaces — útil quando a VPS/VM tem mais de um IP fixo e
# cada projeto deve ficar isolado no seu próprio endereço. Deve ser sempre
# um IP realmente presente numa interface local (nunca um IP digitado à mão
# / elástico-NAT) — ver _add_ask_basic_info em lib/project_add.sh.
# Para letsencrypt/none usamos o template HTTP simples (o Certbot reescreve o
# arquivo para adicionar HTTPS na primeira emissão). Para selfsigned, geramos
# já com os dois server blocks (80 -> redirect, 443 com o certificado).
generate_nginx_vhost() {
    local name="$1" ssl_mode="$2" server_names="$3" port="$4" app_dir="$5" log_dir="$6"
    local ssl_cert="${7:-}" ssl_key="${8:-}" bind_ip="${9:-}"
    local dest
    dest="$(nginx_vhost_available_path "$name")"

    export PROJECT_NAME="$name" SERVER_NAMES="$server_names" PORT="$port" APP_DIR="$app_dir" LOG_DIR="$log_dir"
    export SSL_CERT="$ssl_cert" SSL_KEY="$ssl_key"

    if [[ -n "$bind_ip" ]]; then
        # IP fixo: escuta só nele (IPv4). Sem coringa IPv6 aqui — fixar num
        # IPv4 específico e ainda escutar "todo IPv6" ao mesmo tempo não faz
        # sentido para o caso de uso (isolar o projeto num endereço só).
        export LISTEN_80="listen ${bind_ip}:80;" LISTEN_443="listen ${bind_ip}:443 ssl;"
        export IPV6_LISTEN_80="" IPV6_LISTEN_443=""
    else
        export LISTEN_80="listen 80;" LISTEN_443="listen 443 ssl;"
        # Só inclui "listen [::]..." se este host realmente suportar IPv6 —
        # caso contrário o `nginx -t` falha (veja ipv6_available em
        # validation.sh) e a criação do projeto inteiro travaria por causa
        # disso.
        if ipv6_available; then
            export IPV6_LISTEN_80="listen [::]:80;" IPV6_LISTEN_443="listen [::]:443 ssl;"
        else
            export IPV6_LISTEN_80="" IPV6_LISTEN_443=""
        fi
    fi

    # shellcheck disable=SC2016  # aspas simples são propositais: lista de nomes p/ envsubst restrito
    case "$ssl_mode" in
        selfsigned)
            render_template "${SM_ROOT_DIR}/templates/nginx.vhost.selfsigned.conf.tpl" "$dest" \
                '$PROJECT_NAME $SERVER_NAMES $PORT $APP_DIR $LOG_DIR $SSL_CERT $SSL_KEY $LISTEN_80 $LISTEN_443 $IPV6_LISTEN_80 $IPV6_LISTEN_443'
            ;;
        *)
            render_template "${SM_ROOT_DIR}/templates/nginx.vhost.http.conf.tpl" "$dest" \
                '$PROJECT_NAME $SERVER_NAMES $PORT $APP_DIR $LOG_DIR $LISTEN_80 $IPV6_LISTEN_80'
            ;;
    esac
}

enable_nginx_vhost() {
    local name="$1"
    ln -sf "$(nginx_vhost_available_path "$name")" "$(nginx_vhost_enabled_path "$name")"
}

# test_and_reload_nginx: só recarrega se `nginx -t` passar. Se falhar, o vhost
# problemático permanece em sites-available/sites-enabled mas o Nginx que já
# está rodando (com a config antiga) não é derrubado.
test_and_reload_nginx() {
    local out
    if ! out="$(nginx -t 2>&1)"; then
        print_err "Configuração do Nginx inválida. O Nginx NÃO foi recarregado."
        echo "$out" | sed 's/^/    /'
        return 1
    fi
    systemctl reload nginx
}

remove_nginx_vhost() {
    local name="$1"
    rm -f "$(nginx_vhost_enabled_path "$name")" "$(nginx_vhost_available_path "$name")"
    test_and_reload_nginx || print_warn "Revise a configuração do Nginx manualmente após remover o vhost de '${name}'."
}
