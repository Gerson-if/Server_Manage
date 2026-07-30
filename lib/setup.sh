#!/usr/bin/env bash
# =============================================================================
# lib/setup.sh — Opção 1: Configurar Servidor (executado uma vez)
# =============================================================================
if [[ -n "${SM_SETUP_LOADED:-}" ]]; then
    return 0 2>/dev/null || exit 0
fi
SM_SETUP_LOADED=1

# Pacotes considerados críticos: se a instalação falhar, não faz sentido
# seguir em frente (o resto do script depende deles).
_setup_apt_update() {
    apt-get update -y
}

_setup_apt_upgrade() {
    apt-get -y -o Dpkg::Options::="--force-confdef" -o Dpkg::Options::="--force-confold" upgrade
}

_setup_install_python() {
    apt-get install -y python3 python3-pip python3-venv python3-dev build-essential
}

_setup_install_git() {
    apt-get install -y git
}

_setup_install_postgresql() {
    apt-get install -y postgresql postgresql-contrib
}

_setup_install_nginx() {
    apt-get install -y nginx
}

_setup_install_certbot() {
    apt-get install -y certbot python3-certbot-nginx
}

_setup_install_extras() {
    apt-get install -y gettext-base ufw curl dnsutils unzip acl
}

# smoke test: cria um venv temporário, instala o Gunicorn nele e confirma que
# o binário roda. É assim que validamos "instalar Gunicorn" sem manter um
# Gunicorn global compartilhado (o real, usado pelos projetos, sempre vive
# dentro do venv de cada projeto — ver lib/project_add.sh).
_setup_smoke_test_gunicorn() {
    local tmpdir
    tmpdir="$(mktemp -d)"
    python3 -m venv "${tmpdir}/venv" \
        && "${tmpdir}/venv/bin/pip" install --quiet --upgrade pip gunicorn \
        && "${tmpdir}/venv/bin/gunicorn" --version >/dev/null 2>&1
    local rc=$?
    rm -rf "$tmpdir"
    return $rc
}

_setup_configure_ufw() {
    ufw allow OpenSSH >/dev/null
    ufw allow 'Nginx Full' >/dev/null
    ufw --force enable >/dev/null
}

_setup_create_directories() {
    mkdir -p "$SM_PROJECTS_DIR" "$SM_LOG_DIR" "$SM_STATE_DIR" "$SM_SELFSIGNED_DIR"
    chmod 755 "$SM_PROJECTS_DIR"
}

setup_server() {
    print_header "CONFIGURAR SERVIDOR"
    print_wizard_intro

    if is_server_configured; then
        print_info "O servidor já foi configurado anteriormente ($(grep configured_at "$SM_SETUP_MARKER" 2>/dev/null | cut -d= -f2))."
        confirm_yes_no "Deseja rodar novamente para checar/corrigir componentes?" "S" || return 0
    fi

    export DEBIAN_FRONTEND=noninteractive

    print_step "Verificações de pré-requisitos"
    check_disk_space / 2048
    check_memory 512
    echo

    print_step "Pacotes do sistema (etapas críticas — falha aqui interrompe a configuração)"
    run_step critico "Atualizando lista de pacotes (apt update)"        _setup_apt_update
    run_step critico "Atualizando pacotes do sistema (apt upgrade)"     _setup_apt_upgrade
    run_step critico "Instalando Python 3, pip e venv"                 _setup_install_python
    run_step critico "Instalando Git"                                  _setup_install_git
    run_step critico "Instalando PostgreSQL"                           _setup_install_postgresql
    run_step critico "Instalando Nginx"                                _setup_install_nginx
    run_step critico "Validando venv + instalação do Gunicorn (smoke test)" _setup_smoke_test_gunicorn

    echo
    print_step "Pacotes complementares (etapas opcionais — falha aqui apenas avisa)"
    run_step opcional "Instalando Certbot (SSL Let's Encrypt)"          _setup_install_certbot
    run_step opcional "Instalando utilitários (envsubst, ufw, dig...)"  _setup_install_extras

    echo
    print_step "Firewall (UFW)"
    if command_exists ufw; then
        run_step opcional "Configurando UFW (libera OpenSSH e Nginx Full)" _setup_configure_ufw
    else
        print_warn "UFW não disponível — pulando configuração de firewall."
    fi

    echo
    print_step "Estrutura base de diretórios"
    run_step critico "Criando estrutura em ${SM_PROJECTS_DIR}, ${SM_LOG_DIR}, ${SM_STATE_DIR}" _setup_create_directories

    echo
    print_step "Versões instaladas"
    check_versions

    mark_server_configured
    log_action_user "OK" "Servidor configurado com sucesso."
    echo
    print_ok "Servidor configurado com sucesso. Já é possível adicionar projetos (opção 2)."
}
