#!/usr/bin/env bash
# =============================================================================
#  install-docker-redis-portainer.sh
#  Instala Docker Engine, Docker Compose (plugin), Redis y Portainer CE.
#
#  Sistemas soportados:
#    - Debian 12 (bookworm)
#    - Debian 13 (trixie)
#    - Ubuntu (22.04, 24.04 y posteriores)
#
#  Uso:
#    sudo bash install-docker-redis-portainer.sh
#
#  Variables opcionales (se pasan delante del comando):
#    REDIS_PASSWORD        Contraseña de Redis (si se omite, se genera una)
#    REDIS_BIND            IP donde escucha Redis en el host   (defecto: 127.0.0.1)
#    REDIS_PORT            Puerto de Redis en el host          (defecto: 6379)
#    PORTAINER_HTTPS_PORT  Puerto HTTPS de Portainer           (defecto: 9443)
#    STACK_DIR             Carpeta del stack                   (defecto: /opt/docker-stack)
#    DOCKER_USER           Usuario que se añade al grupo docker (defecto: el usuario sudo)
#
#  Ejemplo:
#    sudo REDIS_BIND=0.0.0.0 bash install-docker-redis-portainer.sh
#
#  El script es idempotente: puede ejecutarse varias veces sin romper nada.
# =============================================================================
set -Eeuo pipefail

# ----------------------------- Configuración ---------------------------------
REDIS_PORT="${REDIS_PORT:-6379}"
REDIS_BIND="${REDIS_BIND:-127.0.0.1}"
REDIS_PASSWORD="${REDIS_PASSWORD:-}"
PORTAINER_HTTPS_PORT="${PORTAINER_HTTPS_PORT:-9443}"
STACK_DIR="${STACK_DIR:-/opt/docker-stack}"
DOCKER_USER="${DOCKER_USER:-${SUDO_USER:-}}"

export DEBIAN_FRONTEND=noninteractive

# ----------------------------- Utilidades ------------------------------------
log()  { printf '\n\033[1;34m==>\033[0m %s\n' "$*"; }
ok()   { printf '    \033[1;32mOK\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mAVISO:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }

trap 'die "Falló en la línea $LINENO: $BASH_COMMAND"' ERR

# ----------------------------- Comprobaciones --------------------------------
[[ $EUID -eq 0 ]] || die "Ejecuta el script como root: sudo bash $0"
command -v apt-get >/dev/null 2>&1 || die "Este script requiere un sistema basado en apt."
[[ -r /etc/os-release ]] || die "No se encuentra /etc/os-release."

# shellcheck disable=SC1091
. /etc/os-release

case "${ID:-}" in
  debian)
    case "${VERSION_CODENAME:-}" in
      bookworm|trixie) DOCKER_DISTRO="debian"; CODENAME="$VERSION_CODENAME" ;;
      *) die "Debian '${VERSION_CODENAME:-desconocido}' no soportado. Usa Debian 12 (bookworm) o 13 (trixie)." ;;
    esac
    ;;
  ubuntu)
    DOCKER_DISTRO="ubuntu"
    CODENAME="${UBUNTU_CODENAME:-${VERSION_CODENAME:-}}"
    [[ -n "$CODENAME" ]] || die "No se pudo determinar el codename de Ubuntu."
    ;;
  *)
    die "Sistema '${ID:-desconocido}' no soportado. Usa Debian 12/13 o Ubuntu."
    ;;
esac

ARCH="$(dpkg --print-architecture)"
log "Sistema detectado: ${PRETTY_NAME:-$ID} (${CODENAME}, ${ARCH})"

if command -v systemctl >/dev/null 2>&1 && ! systemctl is-system-running >/dev/null 2>&1; then
  warn "systemd no reporta estado 'running'; se continúa, pero revisa 'systemctl status' si Docker no arranca."
fi

# ----------------------------- 1. Paquetes base ------------------------------
log "Actualizando índices de apt e instalando dependencias base"
apt-get update -y
apt-get install -y ca-certificates curl openssl
ok "Dependencias base instaladas"

# ----------------------------- 2. Limpieza de paquetes en conflicto ----------
log "Eliminando paquetes de Docker de la distribución que entran en conflicto (si existen)"
CONFLICTING=(docker.io docker-doc docker-compose docker-compose-v2 podman-docker containerd runc)
TO_REMOVE=()
for pkg in "${CONFLICTING[@]}"; do
  if dpkg -s "$pkg" >/dev/null 2>&1; then TO_REMOVE+=("$pkg"); fi
done
if (( ${#TO_REMOVE[@]} > 0 )); then
  apt-get remove -y "${TO_REMOVE[@]}"
  ok "Eliminados: ${TO_REMOVE[*]}"
else
  ok "No hay paquetes en conflicto"
fi

# ----------------------------- 3. Repositorio oficial de Docker --------------
log "Configurando el repositorio oficial de Docker (${DOCKER_DISTRO}/${CODENAME})"
install -m 0755 -d /etc/apt/keyrings
curl -fsSL "https://download.docker.com/linux/${DOCKER_DISTRO}/gpg" -o /etc/apt/keyrings/docker.asc
chmod a+r /etc/apt/keyrings/docker.asc

# Formato deb822 (recomendado por Docker). Se elimina el formato antiguo si existe.
rm -f /etc/apt/sources.list.d/docker.list
cat > /etc/apt/sources.list.d/docker.sources <<EOF
Types: deb
URIs: https://download.docker.com/linux/${DOCKER_DISTRO}
Suites: ${CODENAME}
Components: stable
Architectures: ${ARCH}
Signed-By: /etc/apt/keyrings/docker.asc
EOF
apt-get update -y
ok "Repositorio configurado"

# ----------------------------- 4. Docker Engine + Compose --------------------
log "Instalando Docker Engine, Buildx y Docker Compose (plugin)"
apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
ok "Paquetes de Docker instalados"

# Configuración de logs con rotación para evitar que llenen el disco
DAEMON_JSON=/etc/docker/daemon.json
if [[ ! -f "$DAEMON_JSON" ]]; then
  mkdir -p /etc/docker
  cat > "$DAEMON_JSON" <<'EOF'
{
  "log-driver": "json-file",
  "log-opts": {
    "max-size": "10m",
    "max-file": "3"
  }
}
EOF
  ok "Rotación de logs configurada en $DAEMON_JSON"
  RESTART_DOCKER=1
else
  ok "$DAEMON_JSON ya existe; no se modifica"
  RESTART_DOCKER=0
fi

systemctl enable docker containerd >/dev/null 2>&1 || true
if (( RESTART_DOCKER )); then
  systemctl restart docker
else
  systemctl start docker
fi

log "Esperando a que el daemon de Docker responda"
for _ in $(seq 1 30); do
  if docker info >/dev/null 2>&1; then break; fi
  sleep 1
done
docker info >/dev/null 2>&1 || die "El daemon de Docker no responde. Revisa: journalctl -u docker"
ok "Docker activo: $(docker --version)"
ok "Compose: $(docker compose version)"

# ----------------------------- 5. Usuario en el grupo docker -----------------
if [[ -n "$DOCKER_USER" && "$DOCKER_USER" != "root" ]]; then
  if id "$DOCKER_USER" >/dev/null 2>&1; then
    usermod -aG docker "$DOCKER_USER"
    ok "Usuario '$DOCKER_USER' añadido al grupo docker (requiere cerrar sesión para aplicar)"
  else
    warn "El usuario '$DOCKER_USER' no existe; se omite."
  fi
fi

# ----------------------------- 6. Stack: Redis + Portainer -------------------
log "Preparando el stack en ${STACK_DIR}"
mkdir -p "$STACK_DIR"
ENV_FILE="$STACK_DIR/.env"
COMPOSE_FILE="$STACK_DIR/docker-compose.yml"

# Reutiliza la contraseña existente para que las re-ejecuciones no la cambien.
if [[ -z "$REDIS_PASSWORD" && -f "$ENV_FILE" ]]; then
  REDIS_PASSWORD="$(grep -E '^REDIS_PASSWORD=' "$ENV_FILE" | head -n1 | cut -d= -f2- || true)"
fi
if [[ -z "$REDIS_PASSWORD" ]]; then
  REDIS_PASSWORD="$(openssl rand -hex 24)"
  ok "Contraseña de Redis generada automáticamente"
fi

umask 077
cat > "$ENV_FILE" <<EOF
REDIS_PASSWORD=${REDIS_PASSWORD}
REDIS_BIND=${REDIS_BIND}
REDIS_PORT=${REDIS_PORT}
PORTAINER_HTTPS_PORT=${PORTAINER_HTTPS_PORT}
EOF
chmod 600 "$ENV_FILE"
umask 022

cat > "$COMPOSE_FILE" <<'EOF'
name: docker-stack

services:
  redis:
    image: redis:7-alpine
    container_name: redis
    restart: unless-stopped
    environment:
      REDIS_PASSWORD: ${REDIS_PASSWORD}
    # $$ evita que Compose interpole la variable; el shell del contenedor la lee.
    command: ["sh", "-c", "exec redis-server --appendonly yes --requirepass \"$$REDIS_PASSWORD\""]
    ports:
      - "${REDIS_BIND}:${REDIS_PORT}:6379"
    volumes:
      - redis_data:/data
    healthcheck:
      test: ["CMD-SHELL", "redis-cli --no-auth-warning -a \"$$REDIS_PASSWORD\" ping | grep -q PONG"]
      interval: 10s
      timeout: 5s
      retries: 5

  portainer:
    image: portainer/portainer-ce:lts
    container_name: portainer
    restart: unless-stopped
    ports:
      - "${PORTAINER_HTTPS_PORT}:9443"
    volumes:
      - /var/run/docker.sock:/var/run/docker.sock
      - portainer_data:/data

volumes:
  redis_data:
  portainer_data:
EOF
ok "Archivos creados: $COMPOSE_FILE y $ENV_FILE (permisos 600)"

log "Descargando imágenes y levantando los servicios"
cd "$STACK_DIR"
docker compose pull
docker compose up -d --remove-orphans
ok "Servicios iniciados"

log "Comprobando el estado de Redis"
status="starting"
for _ in $(seq 1 30); do
  status="$(docker inspect -f '{{.State.Health.Status}}' redis 2>/dev/null || echo starting)"
  [[ "$status" == "healthy" ]] && break
  sleep 1
done
if [[ "$status" == "healthy" ]]; then
  ok "Redis healthy"
else
  warn "Redis no está 'healthy' (estado: $status). Revisa: docker logs redis"
fi

# ----------------------------- Resumen ---------------------------------------
IP_LOCAL="$(hostname -I 2>/dev/null | awk '{print $1}')"
IP_LOCAL="${IP_LOCAL:-IP_DEL_SERVIDOR}"

cat <<EOF

============================================================
  Instalación completada
============================================================
  Docker     : $(docker --version)
  Compose    : $(docker compose version --short 2>/dev/null || docker compose version)

  Portainer  : https://${IP_LOCAL}:${PORTAINER_HTTPS_PORT}
               (crea el usuario administrador en los primeros 5 minutos;
                si pasan, reinicia el contenedor: docker restart portainer)

  Redis      : ${REDIS_BIND}:${REDIS_PORT}
  Contraseña : guardada en ${ENV_FILE}
               Ver con: sudo grep REDIS_PASSWORD ${ENV_FILE}
  Prueba     : docker exec -it redis redis-cli -a '<CONTRASEÑA>' ping

  Stack      : cd ${STACK_DIR} && docker compose ps

  Notas de seguridad:
   - Quien pertenece al grupo 'docker' tiene privilegios equivalentes a root.
   - Redis solo escucha en ${REDIS_BIND}. Para exponerlo, usa REDIS_BIND=0.0.0.0
     y restringe el acceso con el firewall (ufw/nftables).
   - Portainer tiene acceso al socket de Docker: protégelo con contraseña fuerte.
============================================================
EOF
