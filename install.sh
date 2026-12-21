#!/usr/bin/env bash
set -Eeuo pipefail

REPO="FireXar/FireXar-Store"
BRANCH="main"
PACKAGE="FIREXAR-STORE-1.0.0-rc2-INSTALLER1.zip"
SHA256="2c5fe7455e56f006e56083fa68054e3f6552eeb75c96e6bb7ebd13a5e39ff7b5"
WORKDIR="/tmp/firexar-store-installer"

if [[ "${EUID}" -ne 0 ]]; then
  echo "[ERROR] Ejecutá este instalador como root."
  exit 1
fi

echo "=============================================="
echo "       FIREXAR STORE - INSTALADOR RC2"
echo "=============================================="

command -v curl >/dev/null 2>&1 || {
  apt-get update
  apt-get install -y curl ca-certificates
}
command -v unzip >/dev/null 2>&1 || {
  apt-get update
  apt-get install -y unzip
}
command -v sha256sum >/dev/null 2>&1 || {
  apt-get update
  apt-get install -y coreutils
}

mkdir -p "$WORKDIR"
cd "$WORKDIR"

echo "[1/4] Descargando paquete..."
curl -fL --retry 3 --retry-delay 2 \
  "https://raw.githubusercontent.com/${REPO}/${BRANCH}/${PACKAGE}" \
  -o "$PACKAGE"

echo "[2/4] Verificando integridad..."
echo "${SHA256}  ${PACKAGE}" | sha256sum -c -

echo "[3/4] Extrayendo paquete..."
rm -rf extracted
mkdir extracted
unzip -q "$PACKAGE" -d extracted

INSTALLER="$(find extracted -type f -path '*/Instalador/install.sh' -print -quit)"
if [[ -z "$INSTALLER" ]]; then
  echo "[ERROR] No se encontró Instalador/install.sh dentro del ZIP."
  echo "Revisá que hayas subido el ZIP correcto al repositorio."
  exit 1
fi

echo "[4/4] Iniciando instalación..."
chmod +x "$INSTALLER"
bash "$INSTALLER" --install
