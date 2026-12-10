#!/usr/bin/env bash
# deploy.sh - lo ejecuta el runner self-hosted de GitHub Actions en el EC2.
#
# 1. Copia el código recién descargado (checkout) a la carpeta de la app,
#    conservando venv/, .env, logs/ y backups/.
# 2. Instala/actualiza dependencias de Python.
# 3. Instala/actualiza el servicio de systemd y reinicia la app.
# 4. Actualiza la config de Nginx, la valida y recarga Nginx.
# 5. Verifica que la app responda (si no responde, el job falla en rojo
#    y muestra los últimos logs).
#
# Uso: bash deploy/deploy.sh <carpeta_del_checkout>

set -euo pipefail

SRC_DIR="${1:?Falta la carpeta del checkout}"
APP_DIR="${APP_DIR:-$HOME/gestion_NG}"
SERVICE="gestion-ng"
UNIT_FILE="/etc/systemd/system/$SERVICE.service"
NGINX_SITE="/etc/nginx/sites-available/gestion_ng"

echo "==> Copiando código a $APP_DIR"
mkdir -p "$APP_DIR"
rsync -a --delete \
    --exclude '.git/' \
    --exclude 'venv/' \
    --exclude '.env' \
    --exclude 'logs/' \
    --exclude 'backups/' \
    --exclude '.app.pid' \
    "$SRC_DIR"/ "$APP_DIR"/

cd "$APP_DIR"

[ -f .env ] || { echo "ERROR: no existe $APP_DIR/.env (corre ./scripts/install.sh una vez por SSH)"; exit 1; }

echo "==> Dependencias de Python"
[ -x venv/bin/python ] || python3 -m venv venv
venv/bin/pip install --quiet --upgrade pip
venv/bin/pip install --quiet -r requirements.txt

echo "==> systemd: actualizar servicio y reiniciar la app"
if ! sudo cmp -s "deploy/systemd/$SERVICE.service" "$UNIT_FILE"; then
    sudo install -m 644 "deploy/systemd/$SERVICE.service" "$UNIT_FILE"
    sudo systemctl daemon-reload
fi
sudo systemctl enable --quiet "$SERVICE"
sudo systemctl restart "$SERVICE"

echo "==> Nginx: actualizar config, validar y recargar"
if ! sudo cmp -s deploy/nginx/gestion_ng.conf "$NGINX_SITE"; then
    sudo install -m 644 deploy/nginx/gestion_ng.conf "$NGINX_SITE"
fi
sudo ln -sf "$NGINX_SITE" /etc/nginx/sites-enabled/gestion_ng
sudo rm -f /etc/nginx/sites-enabled/default
sudo nginx -t
sudo systemctl reload nginx

echo "==> Health check"
if ! curl -fsS -o /dev/null --retry 10 --retry-delay 2 --retry-connrefused http://127.0.0.1:5000/; then
    echo "ERROR: la app no responde. Últimos logs:"
    sudo journalctl -u "$SERVICE" -n 50 --no-pager
    exit 1
fi
curl -fsS -o /dev/null http://127.0.0.1/
echo "Deploy OK: $(git -C "$SRC_DIR" rev-parse --short HEAD)"
