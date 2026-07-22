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

# check_domain_dns <domain>: compara o IP público do servidor com o que o
# domínio resolve. Não bloqueia (DNS pode propagar depois) — só avisa.
check_domain_dns() {
    local domain="$1" server_ip domain_ip

    server_ip="$(curl -fsS4 --max-time 5 https://ifconfig.me 2>/dev/null || true)"
    if [[ -z "$server_ip" ]]; then
        print_warn "Não foi possível determinar o IP público deste servidor para validar o DNS."
        return 1
    fi

    if command_exists dig; then
        domain_ip="$(dig +short A "$domain" | tail -n1)"
    else
        domain_ip="$(getent ahostsv4 "$domain" 2>/dev/null | awk '{print $1; exit}')"
    fi

    if [[ -z "$domain_ip" ]]; then
        print_warn "O domínio '${domain}' ainda não resolve para nenhum IP. Verifique o DNS antes de emitir SSL."
        return 1
    fi

    if [[ "$domain_ip" != "$server_ip" ]]; then
        print_warn "O domínio '${domain}' aponta para ${domain_ip}, mas o IP deste servidor é ${server_ip}."
        return 1
    fi

    print_ok "DNS de '${domain}' aponta corretamente para este servidor (${server_ip})."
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
