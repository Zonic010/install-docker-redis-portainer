# install-docker-redis-portainer

Script de instalación automática de **Docker Engine**, **Docker Compose (plugin)**, **Redis** y **Portainer CE**.

## Sistemas soportados

| Sistema | Versión | Codename |
|---|---|---|
| Debian | 12 | bookworm |
| Debian | 13 | trixie |
| Ubuntu | 22.04 y posteriores | jammy, noble, ... |

Requiere root (o `sudo`), arquitectura `amd64` o `arm64`, y acceso a internet.

## Requisitos previos: curl, sudo y git

El script usa `curl` para descargar la clave de Docker. Para clonar el repositorio necesitas `git`, y para ejecutar comandos como administrador necesitas `sudo`. En Debian mínimo es posible que alguno no esté instalado.

1. Entra como root (`su -` en Debian si no tienes `sudo` todavía).
2. Actualiza los índices e instala los tres paquetes (funciona igual en Debian 12/13 y Ubuntu):
   ```bash
   apt update
   apt install -y curl sudo git
   ```
3. (Opcional, Debian) Para que tu usuario pueda usar `sudo`, añádelo al grupo `sudo` y vuelve a iniciar sesión:
   ```bash
   usermod -aG sudo TU_USUARIO
   ```
4. Verifica las instalaciones:
   ```bash
   curl --version | head -n1
   sudo --version | head -n1
   git --version
   ```

En Ubuntu, `sudo` suele venir instalado y el primer usuario ya pertenece al grupo `sudo`, así que normalmente solo necesitas los pasos 2 y 4.

## Uso rápido

```bash
git clone https://github.com/Zonic010/install-docker-redis-portainer.git
cd install-docker-redis-portainer
sudo bash install-docker-redis-portainer.sh
```

O directamente desde GitHub (revisa el script antes de ejecutarlo):

```bash
curl -fsSL https://raw.githubusercontent.com/Zonic010/install-docker-redis-portainer/main/install-docker-redis-portainer.sh -o install.sh
less install.sh
sudo bash install.sh
```

## Qué hace el script

1. Detecta el sistema operativo y valida que sea Debian 12/13 o Ubuntu.
2. Elimina paquetes de Docker de la distribución que entran en conflicto (`docker.io`, `containerd`, `runc`, etc.).
3. Añade el repositorio oficial de Docker (`download.docker.com`) con su clave GPG, en formato deb822.
4. Instala `docker-ce`, `docker-ce-cli`, `containerd.io`, `docker-buildx-plugin` y `docker-compose-plugin`.
5. Configura rotación de logs en `/etc/docker/daemon.json` (solo si el archivo no existe).
6. Crea un stack en `/opt/docker-stack` con:
   - **Redis 7** (`redis:7-alpine`) con persistencia AOF, contraseña y healthcheck.
   - **Portainer CE** (`portainer/portainer-ce:lts`) con acceso al socket de Docker.
7. Levanta los servicios con `docker compose up -d`.

## Variables opcionales

| Variable | Defecto | Descripción |
|---|---|---|
| `REDIS_PASSWORD` | generada | Contraseña de Redis. Si se omite se genera una de 48 caracteres hex. |
| `REDIS_BIND` | `127.0.0.1` | IP del host donde escucha Redis. Usa `0.0.0.0` para exponerlo. |
| `REDIS_PORT` | `6379` | Puerto de Redis en el host. |
| `PORTAINER_HTTPS_PORT` | `9443` | Puerto HTTPS de Portainer. |
| `STACK_DIR` | `/opt/docker-stack` | Carpeta del stack. |
| `DOCKER_USER` | usuario que ejecuta `sudo` | Usuario que se añade al grupo `docker`. |

Ejemplo:

```bash
sudo REDIS_BIND=0.0.0.0 PORTAINER_HTTPS_PORT=9443 bash install-docker-redis-portainer.sh
```

## Después de instalar

- **Portainer:** abre `https://IP_DEL_SERVIDOR:9443` y crea el usuario administrador (la contraseña debe tener al menos 12 caracteres). En la pantalla "New Portainer installation" te pedirá el **Setup token**, explicado abajo.

### Dónde encontrar el Setup token de Portainer

Portainer 2.43 / 2.39.4 y posteriores exige un token de configuración en la primera instalación. Está en los logs del contenedor, en la línea que contiene `setup_token=`:

```bash
docker logs portainer 2>&1 | grep setup_token=
```

Copia solo el valor del token (sin el texto `setup_token=`) y pégalo en el campo **Setup token**. Si el token es incorrecto o falta, Portainer rechaza la configuración y te remite de nuevo a los logs. Es de un solo uso: no hace falta guardarlo después de crear el administrador.

Si el comando no muestra nada, revisa que el contenedor exista con `docker ps -a | grep portainer` y, si la instalación ya se completó antes, usa tu usuario y contraseña normales.
- **Redis:** la contraseña queda en `/opt/docker-stack/.env` (permisos 600).
  ```bash
  sudo grep REDIS_PASSWORD /opt/docker-stack/.env
  docker exec -it redis redis-cli -a 'CONTRASEÑA' ping   # debe responder PONG
  ```
- **Estado del stack:** `cd /opt/docker-stack && docker compose ps`
- **Usuario sin root:** tras la instalación, cierra sesión y vuelve a entrar para que el grupo `docker` surta efecto.

## Seguridad

- Quien pertenezca al grupo `docker` tiene privilegios equivalentes a root.
- Portainer monta `/var/run/docker.sock`; protege su acceso con una contraseña fuerte y no lo expongas a internet sin VPN o proxy con autenticación.
- Redis escucha solo en localhost por defecto. Si lo expones, usa firewall (`ufw` o `nftables`) y la contraseña generada.

## Idempotencia

El script puede ejecutarse varias veces: reutiliza la contraseña de Redis existente, no sobrescribe `daemon.json` si ya existe y actualiza los contenedores.

## Desinstalación (referencia)

```bash
cd /opt/docker-stack && docker compose down -v
sudo apt remove -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
sudo rm -rf /opt/docker-stack /etc/apt/sources.list.d/docker.sources /etc/apt/keyrings/docker.asc
```

> `down -v` borra los volúmenes de Redis y Portainer (datos incluidos).
