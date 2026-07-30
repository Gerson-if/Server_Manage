#!/usr/bin/env bash
# =============================================================================
# lib/validation.sh — validadores reutilizados por todos os fluxos interativos
# =============================================================================
if [[ -n "${SM_VALIDATION_LOADED:-}" ]]; then
    return 0 2>/dev/null || exit 0
fi
SM_VALIDATION_LOADED=1

command_exists() {
    command -v "$1" >/dev/null 2>&1
}

# --- Nome do projeto -----------------------------------------------------------
# Regras: minúsculas, números, hífen e underscore; 3 a 32 caracteres; não pode
# já existir em /srv/projects (evita colisão de diretório/usuário/systemd unit).
validate_project_name() {
    local name="$1"
    if [[ ! "$name" =~ ^[a-z0-9][a-z0-9_-]{2,31}$ ]]; then
        print_warn "Nome inválido. Use 3-32 caracteres: letras minúsculas, números, '-' ou '_' (deve começar com letra/número)."
        return 1
    fi
    if [[ -d "${SM_PROJECTS_DIR:-/srv/projects}/${name}" ]]; then
        print_warn "Já existe um projeto chamado '${name}'."
        return 1
    fi
    return 0
}

# Igual à anterior, mas para operações onde o projeto DEVE já existir
# (atualizar/remover/reiniciar/backup/restaurar).
validate_existing_project_name() {
    local name="$1"
    if [[ ! -d "${SM_PROJECTS_DIR:-/srv/projects}/${name}" ]]; then
        print_warn "Não existe um projeto chamado '${name}'."
        return 1
    fi
    return 0
}

# --- Domínio ---------------------------------------------------------------
validate_domain() {
    local domain="$1"
    if [[ ! "$domain" =~ ^([a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?\.)+[a-zA-Z]{2,}$ ]]; then
        print_warn "Domínio inválido. Exemplo válido: meusite.com.br"
        return 1
    fi
    return 0
}

# --- Endereço IP -------------------------------------------------------------
is_ip_address() {
    local ip="$1" o
    [[ "$ip" =~ ^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})$ ]] || return 1
    for o in "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" "${BASH_REMATCH[3]}" "${BASH_REMATCH[4]}"; do
        (( o <= 255 )) || return 1
    done
    return 0
}

validate_ip_address() {
    is_ip_address "$1" && return 0
    print_warn "Endereço IP inválido. Exemplo válido: 203.0.113.10"
    return 1
}

# detect_server_ips: lista os IPv4 configurados nas interfaces desta
# máquina (sem loopback) — é a forma confiável de saber quais IPs a VPS/VM
# realmente tem, sem depender de nenhum serviço externo. Cobre o caso comum
# de "IP adicional"/IP flutuante que provedores de VPS atribuem à própria
# interface de rede (DigitalOcean, Hetzner, Vultr, etc.).
detect_server_ips() {
    if command_exists ip; then
        ip -4 -o addr show scope global 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | sort -u
    elif command_exists hostname; then
        hostname -I 2>/dev/null | tr ' ' '\n' | grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' | sort -u
    fi
}

# check_domain_dns <domain>: confere se o domínio resolve para algum dos IPs
# configurados nesta máquina. Não bloqueia (DNS pode propagar depois, e IPs
# NAT'eados/elastic IPs de alguns provedores não aparecem na interface local)
# — só avisa.
check_domain_dns() {
    local domain="$1" domain_ip local_ips ip_list matched=""

    if command_exists dig; then
        domain_ip="$(dig +short A "$domain" 2>/dev/null | tail -n1)"
    else
        domain_ip="$(getent ahostsv4 "$domain" 2>/dev/null | awk '{print $1; exit}')"
    fi

    if [[ -z "$domain_ip" ]]; then
        print_warn "O domínio '${domain}' ainda não resolve para nenhum IP. Verifique o DNS antes de emitir SSL."
        return 1
    fi

    local_ips="$(detect_server_ips)"
    if [[ -z "$local_ips" ]]; then
        print_warn "Não foi possível detectar os IPs deste servidor para comparar — o domínio resolve para ${domain_ip}, confirme manualmente se é este servidor."
        return 1
    fi

    ip_list="$(echo "$local_ips" | tr '\n' ' ')"
    if echo "$local_ips" | grep -qx "$domain_ip"; then
        matched="$domain_ip"
    fi

    if [[ -z "$matched" ]]; then
        print_warn "O domínio '${domain}' aponta para ${domain_ip}, mas os IPs deste servidor são: ${ip_list}"
        print_dim "Se você usa um IP flutuante/elastic IP configurado no painel do provedor, isso pode ser normal — confirme lá."
        return 1
    fi

    print_ok "DNS de '${domain}' aponta corretamente para este servidor (${matched})."
    return 0
}

# --- Porta -----------------------------------------------------------------
# _port_in_use: checagem silenciosa (sem prints), reaproveitada pelo
# validador interativo e pelo sugestor de porta livre.
_port_in_use() {
    local port="$1"
    if ss -ltn 2>/dev/null | awk '{print $4}' | grep -qE "[:.]${port}\$"; then
        return 0
    fi
    if grep -qs "^PORT=${port}\$" "${SM_PROJECTS_DIR:-/srv/projects}"/*/.project.conf 2>/dev/null; then
        return 0
    fi
    return 1
}

validate_port() {
    local port="$1"
    if [[ ! "$port" =~ ^[0-9]+$ ]] || (( port < 1024 || port > 65535 )); then
        print_warn "Porta inválida. Use um número entre 1024 e 65535."
        return 1
    fi

    if _port_in_use "$port"; then
        print_warn "A porta ${port} já está em uso (por outro processo ou projeto)."
        return 1
    fi

    return 0
}

# suggest_free_port [inicio]: primeira porta livre a partir de 8001.
suggest_free_port() {
    local port="${1:-8001}"
    while _port_in_use "$port"; do
        port=$((port + 1))
    done
    echo "$port"
}

# ipv6_available: /proc/net/if_inet6 só existe se o kernel/namespace de rede
# tiver IPv6 habilitado. Muitas VPS baratas, containers (LXC/Docker) e redes
# internas rodam SEM IPv6 — nesse caso, gerar vhosts do Nginx com
# "listen [::]:80" faz o `nginx -t` falhar e quebra a criação de QUALQUER
# projeto. Detectamos isso uma vez e omitimos a linha IPv6 quando não houver
# suporte.
ipv6_available() {
    [[ -f /proc/net/if_inet6 ]]
}

# --- Recursos do host --------------------------------------------------------
# check_disk_space <caminho> <mínimo-em-MB>
check_disk_space() {
    local path="${1:-/}" min_mb="${2:-1024}" avail_mb
    avail_mb="$(df -Pm "$path" | awk 'NR==2 {print $4}')"
    if [[ -z "$avail_mb" ]]; then
        print_warn "Não foi possível checar o espaço em disco de '${path}'."
        return 1
    fi
    if (( avail_mb < min_mb )); then
        print_err "Espaço em disco insuficiente em '${path}': ${avail_mb}MB disponíveis, mínimo recomendado ${min_mb}MB."
        return 1
    fi
    print_dim "Espaço em disco disponível em '${path}': ${avail_mb}MB"
    return 0
}

# check_memory <mínimo-em-MB>
check_memory() {
    local min_mb="${1:-512}" avail_mb
    avail_mb="$(free -m | awk '/^Mem:/ {print $7}')"
    if [[ -z "$avail_mb" ]]; then
        print_warn "Não foi possível checar a memória disponível."
        return 1
    fi
    if (( avail_mb < min_mb )); then
        print_warn "Memória disponível baixa: ${avail_mb}MB (recomendado pelo menos ${min_mb}MB). A instalação pode ficar lenta ou falhar."
        return 1
    fi
    print_dim "Memória disponível: ${avail_mb}MB"
    return 0
}

# --- Versões instaladas ------------------------------------------------------
# Imprime as versões relevantes e avisa se estiverem abaixo do recomendado.
check_versions() {
    local py_version pg_version nginx_version

    if command_exists python3; then
        py_version="$(python3 --version 2>&1 | awk '{print $2}')"
        print_dim "Python: ${py_version}"
    else
        print_warn "Python 3 não encontrado."
    fi

    if command_exists psql; then
        pg_version="$(psql --version 2>&1 | awk '{print $3}')"
        print_dim "PostgreSQL client: ${pg_version}"
    else
        print_warn "Cliente PostgreSQL não encontrado."
    fi

    if command_exists nginx; then
        nginx_version="$(nginx -v 2>&1 | sed -E 's/^nginx version: nginx\/([0-9.]+).*/\1/')"
        print_dim "Nginx: ${nginx_version}"
    else
        print_warn "Nginx não encontrado."
    fi
}
