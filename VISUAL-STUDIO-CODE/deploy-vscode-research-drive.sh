#!/usr/bin/env bash
set +x
set -euo pipefail
umask 077

die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

[[ $# -eq 0 || ( $# -eq 1 && $1 == --update ) ]] ||
  die 'Usage: bash deploy-vscode-research-drive.sh [--update]'
(( EUID != 0 )) || die 'Run as your Ubuntu SSH user, without sudo.'
source /etc/os-release
[[ $ID == ubuntu && $VERSION_ID == 24.04 && -d /run/systemd/system ]] ||
  die 'Run this on an Ubuntu 24.04 VM with systemd.'

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
env_file="$script_dir/.env"
service_user=codeserver
mount_dir=/srv/code-server/research-drive
cache_root=/srv/code-server/rclone-cache
rclone_config=/etc/rclone/research-drive.conf
service=research-drive-rclone.service
unit_file="/etc/systemd/system/$service"

compose() { sudo docker compose --env-file "$env_file" -f "$script_dir/docker-compose.yaml" "$@"; }
mount_fstype() { findmnt --raw --noheadings --nocanonicalize --output FSTYPE --mountpoint "$mount_dir"; }

sudo -v || die 'This SSH user needs sudo for the browser deployment.'
sudo docker compose version >/dev/null || die 'Run prepare-vscode-docker.sh first.'

load_state=$(systemctl show --property=LoadState --value "$service")
if [[ $load_state != not-found ]]; then
  [[ $load_state == loaded && $(systemctl show --property=FragmentPath --value "$service") == "$unit_file" &&
     $(systemctl show --property=User --value "$service") == "$service_user" &&
     $(systemctl show --property=ExecStart --value "$service") == *"mount research-drive: $mount_dir "* ]] ||
    die "$service belongs to another setup or has an unexpected configuration. It was not changed."
fi
if mountpoint -q "$mount_dir"; then
  [[ $load_state == loaded && $(mount_fstype) == fuse.rclone ]] && systemctl is-active --quiet "$service" ||
    die "$mount_dir is already mounted by another setup. It was not changed."
fi

read_setting() {
  local line prefix="$1='"
  line=$(sudo grep -e "^$1=" -- "$env_file") || die "Cannot read $1 from $env_file."
  [[ $line == "$prefix"*\' && $line != *$'\n'* ]] || die "Expected a single-quoted $1 entry in $env_file."
  line=${line#"$prefix"}
  line=${line%\'}
  [[ $line != *\'* && $line != *$'\r'* ]] || die "Invalid $1 entry in $env_file."
  printf '%s' "$line"
}

have_env=0
rd_password=''
obscured=''
if [[ -e $env_file || -L $env_file ]]; then
  have_env=1
  [[ -f $env_file && ! -L $env_file && $(stat -c '%u:%g %a' -- "$env_file") == '0:0 600' ]] ||
    die "$env_file must be a root-owned regular file with mode 600."
  domain=$(read_setting DOMAIN)
  browser_password=$(read_setting CODE_SERVER_PASSWORD)
  [[ -n $browser_password ]] || die 'The saved browser password is empty.'
  [[ $(read_setting CODE_SERVER_USER) == "$service_user" &&
     $(read_setting RD_MOUNT_DIR) == "$mount_dir" && $(read_setting RD_CACHE_DIR) == "$cache_root" ]] ||
    die 'The saved browser account or mount paths differ from this deployment.'
  if [[ ${1:-} != --update ]]; then
    link=$(read_setting RD_SHARED_LINK)
    password_key=$(sudo awk -F= '$1 == "RD_PASSWORD" || $1 == "RD_PASSWORD_OBSCURED" {print $1}' "$env_file")
    case $password_key in
      RD_PASSWORD) rd_password=$(read_setting RD_PASSWORD) ;;
      RD_PASSWORD_OBSCURED) obscured=$(read_setting RD_PASSWORD_OBSCURED) ;;
      *) die 'Expected one saved Research Drive password entry. Run with --update to replace it.' ;;
    esac
  fi
else
  read -r -p 'Public SRC FQDN (hostname only): ' domain || die 'No hostname was read.'
fi

[[ $domain =~ ^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)+$ ]] ||
  die 'Enter a public DNS hostname, without a scheme, port, or path.'
if (( ! have_env )) || [[ ${1:-} == --update ]]; then
  IFS= read -rs -p 'Research Drive share URL (hidden): ' link || die 'No share URL was read.'
  printf '\n' >&2
  IFS= read -rs -p 'Share password (Enter if none): ' rd_password || die 'No password input was read.'
  printf '\n' >&2
fi
[[ $link =~ ^https://hr\.data\.surf\.nl/s/([A-Za-z0-9_-]+)/?$ ]] ||
  die 'Use the full https://hr.data.surf.nl/s/... shared-folder link. Run with --update to replace it.'
token=${BASH_REMATCH[1]}

sudo apt-get update
sudo apt-get install -y --no-install-recommends --no-remove ca-certificates curl fuse3 openssl rclone
[[ -c /dev/fuse ]] || die 'FUSE is unavailable on this VM (/dev/fuse is missing).'
for variable in "${!RCLONE_@}"; do unset "$variable"; done
if (( ! have_env )); then browser_password=$(openssl rand -hex 32); fi

if [[ -n $rd_password ]]; then
  obscured=$(/usr/bin/rclone --config /dev/null obscure - <<< "$rd_password" 2>/dev/null) ||
    die 'rclone could not prepare the share password.'
  [[ -n $obscured ]] || die 'rclone did not return an obscured password.'
fi
unset rd_password
[[ $obscured =~ ^[A-Za-z0-9_-]*$ ]] || die 'Invalid obscured password. Run with --update.'

work_dir=$(mktemp -d)
trap 'rm -f -- "$work_dir"/{.env,rclone.conf,unit}; rmdir -- "$work_dir"' EXIT
cat > "$work_dir/rclone.conf" <<EOF
[research-drive]
type = webdav
url = https://hr.data.surf.nl/public.php/webdav/
vendor = other
user = $token
pass = $obscured
EOF
printf 'Checking Research Drive WebDAV access...\n'
if ! error=$(timeout --kill-after=5s 60s /usr/bin/rclone --config "$work_dir/rclone.conf" \
    lsf research-drive: --max-depth 1 --retries 1 --low-level-retries 1 \
    --contimeout 10s --timeout 20s 2>&1 >/dev/null); then
  case $error in
    *'401 Unauthorized'*) die 'WebDAV 401 Unauthorized. Check the share link and its share password; retry with --update.' ;;
    *) die 'WebDAV listing failed. Check VM connectivity and whether the link still permits listing.' ;;
  esac
fi
printf 'WebDAV OK: the share can be listed.\n'

if ! getent passwd "$service_user" >/dev/null; then
  if ! getent group "$service_user" >/dev/null; then
    sudo groupadd --system "$service_user"
  fi
  sudo useradd --system --gid "$service_user" --create-home \
    --home-dir /var/lib/code-server --shell /usr/sbin/nologin "$service_user"
fi
account=$(getent passwd "$service_user") || die 'Could not look up the codeserver account.'
IFS=: read -r _ _ service_uid service_gid _ service_home service_shell <<< "$account"
[[ $service_uid =~ ^[1-9][0-9]*$ && $service_gid =~ ^[1-9][0-9]*$ && $service_home == /var/lib/code-server &&
   $service_shell == /usr/sbin/nologin && $(id -gn "$service_user") == "$service_user" ]] ||
  die 'The codeserver account must be a non-login account with home /var/lib/code-server and primary group codeserver.'
printf 'Using codeserver service account UID:GID %s:%s\n' "$service_uid" "$service_gid"

if (( have_env )); then
  sudo awk '!/^(RD_SHARED_LINK|RD_PASSWORD|RD_PASSWORD_OBSCURED|PUID|PGID)=/' "$env_file" > "$work_dir/.env"
else
  cat > "$work_dir/.env" <<EOF
CODE_SERVER_USER='$service_user'
RD_MOUNT_DIR='$mount_dir'
RD_CACHE_DIR='$cache_root'
TZ='Europe/Amsterdam'
CODE_SERVER_PASSWORD='$browser_password'
DOMAIN='$domain'
EOF
fi
cat >> "$work_dir/.env" <<EOF
PUID=$service_uid
PGID=$service_gid
RD_SHARED_LINK='$link'
RD_PASSWORD_OBSCURED='$obscured'
EOF

# Do not reuse pending uploads from a different share.
cache_key=$(printf '%s' "$token" | sha256sum)
cache_dir="$cache_root/${cache_key%% *}"
cat > "$work_dir/unit" <<EOF
[Unit]
Description=SURF Research Drive mount for code-server
Wants=network-online.target
After=network-online.target

[Service]
Type=notify
User=$service_user
Group=$service_user
UMask=0077
ExecStart=/usr/bin/rclone mount research-drive: $mount_dir --config $rclone_config --allow-other --default-permissions --umask 077 --vfs-cache-mode full --cache-dir $cache_dir --dir-cache-time 1m --poll-interval 0
TimeoutStartSec=75s
Restart=on-failure
RestartSec=5s

[Install]
WantedBy=multi-user.target
EOF

mount_changed=0
if ! sudo cmp -s -- "$work_dir/rclone.conf" "$rclone_config" || ! sudo cmp -s -- "$work_dir/unit" "$unit_file"; then
  mount_changed=1
  if systemctl is-active --quiet "$service"; then
    if [[ -f $script_dir/docker-compose.yaml ]]; then compose stop code-server; fi
    sudo systemctl stop "$service"
  fi
fi
if ! mountpoint -q "$mount_dir"; then
  [[ ! -L $mount_dir && ( ! -e $mount_dir || -d $mount_dir ) ]] || die "$mount_dir is not a regular directory."
  if [[ -d $mount_dir ]]; then
    contents=$(sudo find "$mount_dir" -mindepth 1 -maxdepth 1 -printf x -quit)
    [[ -z $contents ]] || die "The unmounted $mount_dir contains local files; move them somewhere safe before continuing."
  fi
  sudo install -d -o "$service_user" -g "$service_user" -m 0700 "$mount_dir"
fi
sudo install -d -o "$service_user" -g "$service_user" -m 0700 "$cache_root" "$cache_dir"
sudo grep -qxF user_allow_other /etc/fuse.conf || printf '%s\n' user_allow_other | sudo tee -a /etc/fuse.conf >/dev/null
if (( mount_changed )); then
  if [[ ! -d /etc/rclone ]]; then sudo install -d -o root -g "$service_user" -m 0750 /etc/rclone; fi
  sudo install -o root -g "$service_user" -m 0640 -- "$work_dir/rclone.conf" "$rclone_config"
  sudo install -o root -g root -m 0644 -- "$work_dir/unit" "$unit_file"
  sudo systemctl daemon-reload
fi
sudo install -o root -g root -m 0600 -- "$work_dir/.env" "$env_file"
sudo systemctl enable --now "$service"
[[ $(mount_fstype) == fuse.rclone ]] &&
  sudo -u "$service_user" timeout --kill-after=5s 40s ls -A -- "$mount_dir" >/dev/null ||
  die "Research Drive could not be listed as $service_user. Inspect sudo journalctl -u $service -n 50 --no-pager."

cat > "$script_dir/Dockerfile" <<'EOF'
FROM lscr.io/linuxserver/code-server:latest
RUN apt-get update \
    && apt-get install -y --no-install-recommends bash bzip2 ca-certificates curl git tar \
    && rm -rf /var/lib/apt/lists/*
EOF
printf '*\n' > "$script_dir/Dockerfile.dockerignore"

cat > "$script_dir/docker-compose.yaml" <<'EOF'
name: visualstudio
services:
  code-server:
    build:
      context: .
      dockerfile: Dockerfile
    image: src-vscode-python:local
    restart: unless-stopped
    environment:
      PUID: "${PUID:?Set PUID in .env}"
      PGID: "${PGID:?Set PGID in .env}"
      TZ: "${TZ:-Europe/Amsterdam}"
      PASSWORD: "${CODE_SERVER_PASSWORD:?Set CODE_SERVER_PASSWORD in .env}"
      DEFAULT_WORKSPACE: /config/research-drive
    volumes:
      - ./config:/config
      - /srv/code-server/research-drive:/config/research-drive:rw
    networks: [editor]
  caddy:
    image: caddy:2
    restart: unless-stopped
    depends_on: [code-server]
    environment:
      DOMAIN: "${DOMAIN:?Set DOMAIN in .env}"
    ports: ["80:80", "443:443"]
    volumes:
      - ./Caddyfile:/etc/caddy/Caddyfile:ro
      - caddy_data:/data
      - caddy_config:/config
    networks: [editor]
networks:
  editor:
volumes:
  caddy_data:
  caddy_config:
EOF

cat > "$script_dir/Caddyfile" <<'EOF'
{$DOMAIN} {
    encode zstd gzip
    reverse_proxy code-server:8443
}
EOF

compose config --quiet
compose build --pull code-server
compose pull caddy

# The LinuxServer init maps abc to the dedicated service account.
sudo install -d -o "$service_uid" -g "$service_gid" -m 0700 "$script_dir/config"
sudo chown -R "$service_uid:$service_gid" "$script_dir/config"
compose up -d --no-deps --force-recreate code-server
code_server_ready() {
  compose exec -T --user abc code-server sh -s -- "$service_uid:$service_gid" <<'EOF'
[ "$(id -u):$(id -g)" = "$1" ] && [ -w /config ] &&
  awk '$5 == "/config/research-drive" && / - fuse\.rclone / { found=1 } END { exit !found }' /proc/self/mountinfo &&
  timeout 20s ls -A /config/research-drive >/dev/null
EOF
}
for _ in {1..30}; do
  if code_server_ready; then break; fi
  sleep 1
done
code_server_ready || die 'code-server cannot list the Research Drive FUSE mount as its configured account.'

compose exec -T --user abc code-server bash -lc '
  set -Eeuo pipefail
  CONDA_DIR=/config/anaconda3
  MAMBA_ROOT_PREFIX=/config/micromamba
  case "$(uname -m)" in
    x86_64) conda_arch=x86_64; mamba_arch=linux-64 ;;
    aarch64) conda_arch=aarch64; mamba_arch=linux-aarch64 ;;
    *) echo "Unsupported CPU architecture" >&2; exit 1 ;;
  esac
  if [ ! -x "$CONDA_DIR/bin/conda" ]; then
    installer="$(mktemp --suffix=.sh)"
    trap '\''rm -f -- "$installer"'\'' EXIT
    curl -fL "https://repo.anaconda.com/miniconda/Miniconda3-latest-Linux-${conda_arch}.sh" -o "$installer"
    bash "$installer" -b -p "$CONDA_DIR"
  fi
  if [ ! -x "$MAMBA_ROOT_PREFIX/bin/micromamba" ]; then
    mkdir -p "$MAMBA_ROOT_PREFIX/bin"
    curl -fL "https://micro.mamba.pm/api/micromamba/${mamba_arch}/latest" | tar -xj -C "$MAMBA_ROOT_PREFIX/bin" --strip-components=1 bin/micromamba
  fi
  "$CONDA_DIR/bin/conda" config --set auto_activate_base false
  "$CONDA_DIR/bin/conda" tos accept --override-channels --channel https://repo.anaconda.com/pkgs/main
  "$CONDA_DIR/bin/conda" tos accept --override-channels --channel https://repo.anaconda.com/pkgs/r
  "$CONDA_DIR/bin/conda" install -y -n base ipykernel jupyterlab notebook
  "$CONDA_DIR/bin/python" -m ipykernel install --user --name anaconda-base --display-name "Python (Anaconda base)"
'
extensions=(
  ms-python.python
  ms-toolsai.jupyter
  ms-toolsai.jupyter-renderers
  ms-azuretools.vscode-docker
  ritwickdey.LiveServer
  bierner.markdown-preview-github-styles
  yzane.markdown-pdf
  bierner.markdown-mermaid
)
for extension in "${extensions[@]}"; do
  if ! compose exec -T --user abc code-server /app/code-server/bin/code-server --install-extension "$extension"; then
    printf 'WARNING: Open VSX installation failed for %s.\n' "$extension" >&2
  fi
done

installed=$(compose exec -T --user abc code-server /app/code-server/bin/code-server --list-extensions)
for extension in "${extensions[@]}"; do
  if ! grep -Fixq -- "$extension" <<< "$installed"; then
    printf 'WARNING: %s is not installed in code-server. Check Open VSX availability.\n' "$extension" >&2
  fi
done
code_server_ready || die 'The container can no longer list Research Drive.'
compose up -d caddy
printf '\nBrowser stack started. Open https://%s and verify HTTPS and Research Drive access.\n' "$domain"
