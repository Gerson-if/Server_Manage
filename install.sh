#!/usr/bin/env bash
# =============================================================================
# install.sh — instala o server-manager em /opt e cria o comando `server-manager`
# =============================================================================
# Uso: sudo ./install.sh
#
# Isso é opcional: você pode sempre rodar `sudo ./server-manager.sh` direto
# da pasta extraída. Este instalador só é conveniente para poder digitar
# `sudo server-manager` de qualquer diretório.
set -euo pipefail

INSTALL_DIR="/opt/server-manager"

if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
    echo "Rode como root: sudo $0" >&2
    exit 1
fi

SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

echo "Instalando de ${SRC_DIR} para ${INSTALL_DIR}..."
mkdir -p "$INSTALL_DIR"
cp -a "${SRC_DIR}/." "${INSTALL_DIR}/"

chmod +x "${INSTALL_DIR}/server-manager.sh" "${INSTALL_DIR}/install.sh" "${INSTALL_DIR}/scripts/"*.sh 2>/dev/null || true

ln -sf "${INSTALL_DIR}/server-manager.sh" /usr/local/bin/server-manager

echo
echo "Instalado com sucesso."
echo "A partir de agora, rode:  sudo server-manager"
echo "(ou, direto da pasta:     sudo ${INSTALL_DIR}/server-manager.sh)"
