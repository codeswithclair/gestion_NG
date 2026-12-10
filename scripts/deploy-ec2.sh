#!/usr/bin/env bash
set -euo pipefail

# Obtener el identificador del commit que se va a desplegar.
COMMIT_SHA="${1:?Se requiere el identificador del commit de Git}"

# Entrar al directorio del proyecto en la instancia EC2.
cd /home/ubuntu/gestion_NG

# Descargar los cambios del repositorio.
echo "Descargando cambios de GitHub..."
git fetch origin main

# Utilizar exactamente el commit que activó GitHub Actions.
git checkout --detach "$COMMIT_SHA"

# Verificar que exista la configuración local.
echo "Verificando la configuración de Docker Compose..."
test -f .env
docker compose config --quiet

# Reconstruir y actualizar los contenedores.
echo "Desplegando Noreste Grill con Docker Compose..."
docker compose up -d --build --wait

# Mostrar el estado de los servicios.
echo "Verificando los contenedores..."
docker compose ps

# Comprobar que la aplicación responda correctamente.
echo "Comprobando la aplicación..."
curl --fail --silent --show-error \
  --retry 12 --retry-delay 3 --retry-connrefused \
  http://127.0.0.1:5000/ > /dev/null

echo "Despliegue completado correctamente: $COMMIT_SHA"
