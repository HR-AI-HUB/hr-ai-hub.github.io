# VS Code on Ubuntu with Python, Micromamba, and SURF Research Drive

Version: V08 - 29 December 2026.

This guide is an incremental replacement for [V07](./visualstudiocode-RD-shared-link-UBUNTU-READMEV07.md).
It keeps the complete deployment and adds a Docker prerequisite check and
automatic service-account ID selection so an occupied legacy UID does not
block installation. It deploys Dockerized code-server on the required Ubuntu
24.04 SRC VM, mounts a writable SURF Research Drive shared link, installs
persistent Anaconda and Micromamba installations, registers an Anaconda base
Jupyter kernel, and installs the requested code-server-compatible extensions.

Choose one deployment for your Ubuntu VM:

| Approach | Where VS Code runs | Research Drive in Explorer |
| --- | --- | --- |
| [Browser code-server](#1-purpose-topology-and-prerequisites) | Browser client; Python, Jupyter, and Open VSX extensions run in Docker under `/config`. | `/config/research-drive` |
| [Alternative approach — Remote SSH](#alternative-approach--remote-ssh) | Windows VS Code Desktop connects to Ubuntu. Python, Jupyter, and remote extensions run directly on the VM. Use this for Foundry Toolkit, GitHub Copilot, or Data Wrangler. | `/srv/research-drive` |

For Remote - SSH, **skip sections 1–6**. No Docker, WSL, or Ubuntu desktop is needed.

## Table of contents

- [1. Purpose, topology, and prerequisites](#1-purpose-topology-and-prerequisites)
  - [Prerequisites](#prerequisites)
  - [Check Docker on the Ubuntu VM](#check-docker-on-the-ubuntu-vm)
  - [Install Docker manually on a fresh Ubuntu VM (alternative)](#install-docker-manually-on-a-fresh-ubuntu-vm-alternative)
- [2. Security model](#2-security-model)
  - [Replace the password in an existing `.env`](#replace-the-password-in-an-existing-env)
  - [Read the password for browser login](#read-the-password-for-browser-login)
  - [Required `.env` structure](#required-secrets-format---env-structure)
  - [Test the Research Drive credentials in `.env`](#test-the-research-drive-credentials-in-env)
- [3. Create the interactive deployment script](#3-create-the-interactive-deployment-script)
- [4. Validation checklist](#4-validation-checklist)
  - [First-open prompts in code-server](#first-open-prompts-in-code-server)
- [5. Operations and upgrades](#5-operations-and-upgrades)
  - [Compose changes](#compose-changes)
  - [Additional packages](#additional-packages)
- [6. Troubleshooting](#6-troubleshooting)
  - [`useradd: UID 499999 is not unique`](#useradd-uid-499999-is-not-unique)
  - [`Permission denied` for `/config` during Anaconda or extension installation](#permission-denied-for-config-during-anaconda-or-extension-installation)
  - [Explorer is empty or a terminal refers to `/research-drive`](#explorer-is-empty-or-a-terminal-refers-to-research-drive)
  - [Research Drive mount failure](#research-drive-mount-failure)
  - [Kernel or extension is missing](#kernel-or-extension-is-missing)
  - [GitHub Copilot and Data Wrangler are unavailable in code-server](#github-copilot-and-data-wrangler-are-unavailable-in-code-server)
  - [Foundry Toolkit is unavailable in code-server](#foundry-toolkit-is-unavailable-in-code-server)
  - [Primary Foundry Toolkit solution: official VS Code with Remote - SSH](#primary-foundry-toolkit-solution-official-vs-code-with-remote---ssh)
  - [Browser-only alternative: application calling a Foundry deployment](#browser-only-alternative-application-calling-a-foundry-deployment)
- [Alternative approach — Remote SSH](#alternative-approach--remote-ssh)
  - [Remote SSH step by step](#remote-ssh-step-by-step)
  - [Copy and run the installer](#copy-and-run-the-installer)
  - [Required VS Code extensions for Remote SSH](#required-vs-code-extensions-for-remote-ssh)
  - [Verify or update Research Drive](#verify-or-update-research-drive)
  - [Optional: Foundry Toolkit](#optional-foundry-toolkit)
  - [First SSH connection: verify and save the host](#first-ssh-connection-verify-and-save-the-host)
  - [Optional: Test a Research Drive share from the Ubuntu terminal](#optional-test-a-research-drive-share-from-the-ubuntu-terminal)
- [Appendix A: Install the graphical VS Code app on Ubuntu itself](#appendix-a-install-the-graphical-vs-code-app-on-ubuntu-itself)
- [Appendix B: Full Bash scripts](#appendix-b-full-bash-scripts)
  - [`prepare-vscode-docker.sh`](#prepare-vscode-dockersh)
  - [`setup-src-remote-vscode.sh`](#setup-src-remote-vscodesh)
  - [`connect-research-drive.sh` (optional troubleshooting only)](#connect-research-drivesh)

## 1. Purpose, topology, and prerequisites

```text
Browser -- HTTPS --> Caddy --> code-server container
                                  |
                                  +--> /config/research-drive
                                  |      ^
                                  |      | Docker bind mount
                                  |      |
                                  |   /srv/code-server/research-drive
                                  |      ^
                                  |      | rclone WebDAV/FUSE
                                  |      |
                                  +--> SURF Research Drive shared link
                                  |
                                  +--> /config/anaconda3 and /config/micromamba
```

The only Research Drive path inside the container is `/config/research-drive`. The deployment sets:

```yaml
DEFAULT_WORKSPACE: /config/research-drive
```

Do not use `/research-drive`.

### Prerequisites

- Use Ubuntu 24.04 with `sudo` access. Docker and Docker Compose are not
  preinstalled on every SRC VM; run the prerequisite check below first.
- Ensure the public SRC FQDN resolves to the VM and inbound TCP ports `80` and `443` are available.
- Use a SURF Research Drive shared link with **Upload and edit** permission.
- Allow at least 10 GB free disk space beyond project data.
- Allow outbound access to Docker images, Anaconda, conda-forge, Open VSX, and extension services.

> A code-server user can modify or delete files in the writable shared folder. Use a dedicated shared link with the smallest appropriate scope.

### Check Docker on the Ubuntu VM

Save [prepare-vscode-docker.sh](./prepare-vscode-docker.sh) as `~/VSCode/prepare-vscode-docker.sh`
on the Ubuntu VM, or copy the [full script](#prepare-vscode-dockersh) into that
file. Create `~/VSCode` with `mkdir -p "$HOME/VSCode"` if needed.
Run the commands below from your Ubuntu SSH shell as your administrator
account, not as `root`. The script uses `sudo` where needed.

```bash
cd "$HOME/VSCode" &&
bash -n prepare-vscode-docker.sh &&
bash prepare-vscode-docker.sh
```

| What the script finds | What it does |
| --- | --- |
| Docker daemon, Compose, and Buildx respond | Skips package installation. |
| Docker is missing on Ubuntu 24.04 | Installs Ubuntu's `docker.io` and any missing `docker-compose-v2` and `docker-buildx` packages, then enables and starts Docker. |
| Ubuntu's `docker.io` is running but a plugin is missing | Installs only the missing Ubuntu plugin packages. |
| Existing Docker is not working, or comes from another source and lacks a plugin | Stops with a diagnostic rather than reinstalling Docker or mixing packages. For a stopped system Docker service, check `sudo systemctl status docker --no-pager`. |

APT uses the existing Ubuntu repositories and will not remove conflicting
packages. If the packages are unavailable, check that `universe` is enabled.
Continue only after Docker reports both a **Client** and a **Server**, and both
plugin version checks pass. No `docker` group membership change is needed.

This check does not read or change `.env`, the browser password, `PUID`, or `PGID`.

### Install Docker manually on a fresh Ubuntu VM (alternative)

If you are not using the prerequisite script and Docker and its plugins are
all missing, run this on the VM as your SSH administrator (not as `root`). It
uses Ubuntu 24.04's packages from the `universe` repository. Buildx is needed
because the deployment builds a local image. Do not mix these packages with
packages from Docker's own APT repository.

```bash
sudo apt update &&
sudo apt install docker.io docker-compose-v2 docker-buildx &&
sudo systemctl enable --now docker &&
sudo docker version &&
sudo docker compose version &&
sudo docker buildx version
```

Confirm `sudo docker version` shows both **Client** and **Server** and
`sudo docker compose version` reports Compose v2. If APT cannot find a package,
check that `universe` is enabled or ask the VM administrator.

Then continue with [the deployment script](#3-create-the-interactive-deployment-script).

## 2. Security model

The installer prompts only for values that must be entered manually:

- `RD_SHARED_LINK`
- `RD_PASSWORD`
- `DOMAIN`

On a fresh install, the installer generates `CODE_SERVER_PASSWORD` with
OpenSSL and saves it in the root-owned `~/VSCode/.env` before creating
`docker-compose.yaml` or running `docker compose config` or `up`. It does not
prompt for or print the generated browser password.

### Replace the password in an existing `.env`

To generate a new password, run this whole block in your Ubuntu Bash session
before Docker Compose reads `.env`. It changes only the password entry:

```bash
(
  cd "$HOME/VSCode" || exit 1
  if ! sudo grep -q '^CODE_SERVER_PASSWORD=' .env; then
    printf '%s\n' 'Cannot replace CODE_SERVER_PASSWORD: .env is unreadable or the entry is missing.' >&2
    exit 1
  fi
  new_password=$(openssl rand -hex 32) &&
    sudo sed -i -f - .env <<< "s/^CODE_SERVER_PASSWORD=.*/CODE_SERVER_PASSWORD='$new_password'/"
)
```

The closing `)` ends the block and returns you to the normal shell prompt.
No `quit` or `exit` command is needed. Do not add `&&` after the `sed` command:
Bash would show a `>` prompt while waiting for another command. If that happens,
press `Ctrl+C` and paste the complete block again.

Do not edit `PUID` or `PGID` by hand; the installer sets them from the dedicated
`codeserver` account. If you rerun the installer, answer `y` at the `.env` reuse
prompt to keep the new password. If code-server has already been started,
recreate only that container to apply the change:

```bash
cd "$HOME/VSCode" &&
sudo docker compose up -d --no-deps --force-recreate code-server
```

### Read the password for browser login

Once code-server is running, use this read-only command to copy the password
into its login form. It strips the quotes without dropping any trailing `=`:

```bash
cd "$HOME/VSCode" &&
sudo sed -n "s/^CODE_SERVER_PASSWORD='\([^']*\)'$/\1/p" .env
```

Run this only in a private terminal session. Do not share the terminal screen,
copy its output into chat, or leave the password in terminal scrollback. Store
it in an approved password manager after logging in.

### REQUIRED SECRETS FORMAT |  `.env` structure

After the installer completes, `~/VSCode/.env` has this structure. The values
shown as `REDACTED` are placeholders only; do not replace the generated file
with this example and do not disclose the actual values. `PUID` and `PGID` below
are examples; the installer uses the numeric IDs assigned on your VM.

```dotenv
# SURF Research Drive public shared link. Do not put credentials in this URL.
RD_SHARED_LINK='https://hr.data.surf.nl/s/REDACTED_SHARE_TOKEN'
RD_PASSWORD='REDACTED_OR_EMPTY'

# Dedicated service account and host-side rclone paths.
CODE_SERVER_USER='codeserver'
RD_MOUNT_DIR='/srv/code-server/research-drive'
RD_CACHE_DIR='/srv/code-server/rclone-cache'

# Code Server
PUID=995
PGID=994
TZ='Europe/Amsterdam'
CODE_SERVER_PASSWORD='REDACTED_AUTOMATICALLY_GENERATED_PASSWORD'

# CO domain name at src.surf-hosted.nl
DOMAIN='YOUR_VM.YOUR_CO.src.surf-hosted.nl'
```

To check permissions without displaying secrets:

```bash
cd ~/VSCode
sudo stat -c '%U:%G %a %n' .env
```

Expected output includes `root:root 600`. Do not use `cat .env` on a shared
screen or record it in shell logs.

Do not commit `.env`, copy it to notebooks, include it in screenshots, or paste it into support requests.

### Test the Research Drive credentials in `.env`

Use this read-only check after updating `RD_SHARED_LINK` or `RD_PASSWORD`,
or when Research Drive reports `401 Unauthorized` or `Input/output error`.
It tests whether SURF accepts the values saved on the VM and allows directory
listing, independently of the rclone service, its mount, and Docker. It does
not test write access or use `CODE_SERVER_PASSWORD`.

Once `rclone` is installed and `~/VSCode/.env` exists on the Ubuntu VM, paste
the whole block into your existing SSH session as your administrator. Do not
substitute your link or password into the commands. The check reads the two
entries with `sudo`, uses a temporary configuration held in memory, and
does not print the credentials or file names, change files, or restart services.

```bash
(
  set +x
  cd "$HOME/VSCode" || exit 1
  link=$(sudo sed -n '/^RD_SHARED_LINK=/p' .env) || exit 1
  pass=$(sudo sed -n '/^RD_PASSWORD=/p' .env) || exit 1

  link_pattern="^RD_SHARED_LINK='https://hr[.]data[.]surf[.]nl/s/([A-Za-z0-9_-]+)'$"
  pass_pattern="^RD_PASSWORD='([^']*)'$"
  [[ $link =~ $link_pattern ]] || { echo 'Invalid RD_SHARED_LINK entry' >&2; exit 1; }
  token=${BASH_REMATCH[1]}
  [[ $pass =~ $pass_pattern ]] || { echo 'Invalid RD_PASSWORD entry' >&2; exit 1; }
  obscured=$(rclone obscure - <<< "${BASH_REMATCH[1]}") || exit 1

  RCLONE_CONFIG_RDTEST_TYPE=webdav \
  RCLONE_CONFIG_RDTEST_URL=https://hr.data.surf.nl/public.php/webdav/ \
  RCLONE_CONFIG_RDTEST_VENDOR=other \
  RCLONE_CONFIG_RDTEST_USER="$token" \
  RCLONE_CONFIG_RDTEST_PASS="$obscured" \
    rclone --config /dev/null lsf rdtest: --max-depth 1 --retries 1 >/dev/null &&
    echo 'WebDAV OK: credentials in .env work'
)
```

| Result | What to do |
| --- | --- |
| `WebDAV OK` | SURF accepted the saved credentials and allowed listing. If code-server still reports an I/O error, check the [rclone service and mount](#research-drive-mount-failure). |
| `401 Unauthorized` | Verify the shared-folder link and its password in a private browser window. Check for an expired or revoked share. Correct the values in the VM's `.env` and repeat the test before rerunning the installer. |
| `Invalid RD_SHARED_LINK entry` or `Invalid RD_PASSWORD entry` | Check that each entry appears exactly once and is single-quoted as shown above. Use `RD_PASSWORD=''` only for a share with no password. |

Editing `.env` does not update the running rclone service. Use the existing
[deployment script](#3-create-the-interactive-deployment-script) with `.env`
reuse enabled when applying corrected Research Drive settings; the test itself
does not apply them. Leave `CODE_SERVER_PASSWORD` unchanged.

## 3. Create the interactive deployment script

On the VM, open the deployment script as your SSH administrator, not as `root`:

```bash
mkdir -p "$HOME/VSCode" &&
cd "$HOME/VSCode" &&
nano deploy-vscode-research-drive.sh
```

Paste only the script below into Nano. If a script already exists, replace its
entire contents rather than appending to it. Save with `Ctrl+O`, press `Enter`,
then exit with `Ctrl+X`. Do not replace `.env`.

```bash
#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ENV_FILE="$SCRIPT_DIR/.env"
SERVICE_USER='codeserver'
MOUNT_DIR='/srv/code-server/research-drive'
CACHE_DIR='/srv/code-server/rclone-cache'
RCLONE_CONFIG='/etc/rclone/research-drive.conf'
RCLONE_SERVICE='/etc/systemd/system/research-drive-rclone.service'

die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
prompt_required() { local value; read -r -p "$1: " value; [ -n "$value" ] || die "$1 is required"; printf '%s' "$value"; }

[ "$(id -u)" -ne 0 ] || die 'Run as the SSH administrator, not root.'
sudo -v
command -v docker >/dev/null || die 'Docker is required.'
sudo docker compose version >/dev/null || die 'Docker Compose is required.'

if [ -f "$ENV_FILE" ]; then
  printf 'Reuse existing root-owned .env? [y/N] '
  read -r reuse
else
  reuse=n
fi

if [[ "$reuse" =~ ^[Yy]$ ]]; then
  [ "$(stat -c '%U:%G' "$ENV_FILE")" = 'root:root' ] || die '.env must be owned by root:root'
  [ "$(stat -c '%a' "$ENV_FILE")" = '600' ] || die '.env must have mode 600'
  sudo awk '/^PUID=/{uids++} /^PGID=/{gids++} END{exit !(uids == 1 && gids == 1)}' "$ENV_FILE" ||
    die '.env must contain exactly one PUID= entry and one PGID= entry'
else
  RD_SHARED_LINK="$(prompt_required 'SURF Research Drive shared link URL')"
  [[ "$RD_SHARED_LINK" =~ ^https://hr\.data\.surf\.nl/s/[A-Za-z0-9_-]+$ ]] || die 'Invalid shared-link URL'
  read -r -s -p 'SURF Research Drive password (empty if none): ' RD_PASSWORD
  printf '\n'
  command -v openssl >/dev/null || die 'OpenSSL is required to generate the code-server password'
  CODE_SERVER_PASSWORD="$(openssl rand -base64 32)"
  DOMAIN="$(prompt_required 'Public SRC FQDN')"
  [[ "$DOMAIN" != *://* && "$DOMAIN" != */* ]] || die 'DOMAIN must be a hostname only'
fi

if ! getent passwd "$SERVICE_USER" >/dev/null; then
  if ! getent group "$SERVICE_USER" >/dev/null; then
    sudo groupadd --system "$SERVICE_USER"
  fi
  sudo useradd --system --gid "$SERVICE_USER" --create-home \
    --home-dir /var/lib/code-server --shell /usr/sbin/nologin "$SERVICE_USER"
fi
account="$(getent passwd "$SERVICE_USER")" || die 'Could not look up the codeserver system account'
IFS=: read -r _ _ service_uid service_gid _ service_home service_shell <<< "$account"
[[ "$service_uid" =~ ^[1-9][0-9]*$ && "$service_gid" =~ ^[1-9][0-9]*$ &&
   "$service_home" == /var/lib/code-server && "$service_shell" == /usr/sbin/nologin &&
   "$(id -gn "$SERVICE_USER")" == "$SERVICE_USER" ]] ||
  die 'Existing codeserver account must be a non-login account with home /var/lib/code-server and primary group codeserver'
printf 'Using codeserver service account UID:GID %s:%s\n' "$service_uid" "$service_gid"

if [[ "$reuse" =~ ^[Yy]$ ]]; then
  sudo sed -i -e "s/^PUID=.*/PUID=$service_uid/" -e "s/^PGID=.*/PGID=$service_gid/" "$ENV_FILE"
else
  sudo install -o root -g root -m 600 /dev/null "$ENV_FILE"
  sudo tee "$ENV_FILE" >/dev/null <<EOF
# SURF Research Drive public shared link. Do not put credentials in this URL.
RD_SHARED_LINK='$RD_SHARED_LINK'
RD_PASSWORD='$RD_PASSWORD'

# Dedicated service account and host-side rclone paths.
CODE_SERVER_USER='codeserver'
RD_MOUNT_DIR='/srv/code-server/research-drive'
RD_CACHE_DIR='/srv/code-server/rclone-cache'

# Code Server
PUID=$service_uid
PGID=$service_gid
TZ='Europe/Amsterdam'
CODE_SERVER_PASSWORD='$CODE_SERVER_PASSWORD'

# CO domain name at src.surf-hosted.nl
DOMAIN='$DOMAIN'
EOF
fi

set -a
# shellcheck disable=SC1090
eval "$(sudo cat "$ENV_FILE")"
set +a

[[ "$RD_SHARED_LINK" =~ ^https://hr\.data\.surf\.nl/s/([A-Za-z0-9_-]+)$ ]] || die 'Invalid RD_SHARED_LINK'
TOKEN="${BASH_REMATCH[1]}"
[ "$CODE_SERVER_USER" = "$SERVICE_USER" ] || die 'CODE_SERVER_USER must be codeserver'
[ "$RD_MOUNT_DIR" = "$MOUNT_DIR" ] || die "RD_MOUNT_DIR must be $MOUNT_DIR"
[ "$RD_CACHE_DIR" = "$CACHE_DIR" ] || die "RD_CACHE_DIR must be $CACHE_DIR"
[ "$PUID" = "$service_uid" ] && [ "$PGID" = "$service_gid" ] || die 'PUID/PGID must match the codeserver account'

sudo apt-get update
sudo apt-get install -y ca-certificates curl fuse3 rclone
sudo install -d -o root -g root -m 0755 /srv/code-server
sudo install -d -o "$SERVICE_USER" -g "$SERVICE_USER" -m 0700 "$MOUNT_DIR" "$CACHE_DIR"
sudo install -d -o root -g "$SERVICE_USER" -m 0750 /etc/rclone
sudo grep -qxF user_allow_other /etc/fuse.conf || printf '%s\n' user_allow_other | sudo tee -a /etc/fuse.conf >/dev/null

if [ -n "$RD_PASSWORD" ]; then
  PASSWORD_LINE="pass = $(rclone obscure "$RD_PASSWORD")"
else
  PASSWORD_LINE=''
fi
sudo tee "$RCLONE_CONFIG" >/dev/null <<EOF
[research-drive]
type = webdav
url = https://hr.data.surf.nl/public.php/webdav/
vendor = other
user = $TOKEN
$PASSWORD_LINE
EOF
sudo chown root:"$SERVICE_USER" "$RCLONE_CONFIG"
sudo chmod 0640 "$RCLONE_CONFIG"

sudo tee "$RCLONE_SERVICE" >/dev/null <<EOF
[Unit]
Description=SURF Research Drive mount for code-server
Wants=network-online.target
After=network-online.target

[Service]
Type=simple
User=$SERVICE_USER
Group=$SERVICE_USER
ExecStart=/usr/bin/rclone mount research-drive: $MOUNT_DIR --config $RCLONE_CONFIG --allow-other --vfs-cache-mode full --cache-dir $CACHE_DIR --dir-cache-time 1m --poll-interval 0
ExecStop=/bin/fusermount3 -uz $MOUNT_DIR
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
sudo systemctl daemon-reload
sudo systemctl enable --now research-drive-rclone.service
for _ in {1..10}; do mountpoint -q "$MOUNT_DIR" && break; sleep 1; done
mountpoint -q "$MOUNT_DIR" || die 'Research Drive mount did not become available; inspect systemctl status research-drive-rclone.service'

cat > "$SCRIPT_DIR/Dockerfile" <<'EOF'
FROM lscr.io/linuxserver/code-server:latest
RUN apt-get update \
    && apt-get install -y --no-install-recommends bash bzip2 ca-certificates curl git tar \
    && rm -rf /var/lib/apt/lists/*
EOF

cat > "$SCRIPT_DIR/docker-compose.yaml" <<'EOF'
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

cat > "$SCRIPT_DIR/Caddyfile" <<'EOF'
{$DOMAIN} {
    encode zstd gzip
    reverse_proxy code-server:8443
}
EOF

sudo docker compose -f "$SCRIPT_DIR/docker-compose.yaml" config --quiet
sudo docker compose -f "$SCRIPT_DIR/docker-compose.yaml" build --pull code-server
sudo docker compose -f "$SCRIPT_DIR/docker-compose.yaml" pull caddy

# Keep the image's default init so it can map abc to the host service account.
sudo install -d -m 0700 "$SCRIPT_DIR/config"
sudo chown -R "$PUID:$PGID" "$SCRIPT_DIR/config"
sudo chmod 0700 "$SCRIPT_DIR/config"
sudo docker compose -f "$SCRIPT_DIR/docker-compose.yaml" up -d code-server
code_server_ready() {
  sudo docker compose -f "$SCRIPT_DIR/docker-compose.yaml" exec -T --user abc code-server \
    sh -c '[ "$(id -u):$(id -g)" = "$1" ] && [ -w /config ] && [ -x /config ] &&
      [ -r /config/research-drive ] && [ -w /config/research-drive ] && [ -x /config/research-drive ]' \
    sh "$PUID:$PGID"
}
for _ in {1..30}; do
  if code_server_ready; then break; fi
  sleep 1
done
code_server_ready || die "code-server did not become ready as $PUID:$PGID with writable /config and Research Drive directories"

sudo docker compose -f "$SCRIPT_DIR/docker-compose.yaml" exec -T --user abc code-server \
  bash -lc '
    set -Eeuo pipefail
    CONDA_DIR=/config/anaconda3
    MAMBA_ROOT_PREFIX=/config/micromamba
    case "$(uname -m)" in
      x86_64) anaconda_arch=x86_64; mamba_arch=linux-64 ;;
      aarch64) anaconda_arch=aarch64; mamba_arch=linux-aarch64 ;;
      *) echo "Unsupported CPU architecture" >&2; exit 1 ;;
    esac
    if [ ! -x "$CONDA_DIR/bin/conda" ]; then
      installer="$(mktemp --suffix=.sh)"
      trap "rm -f $installer" EXIT
      curl -fL "https://repo.anaconda.com/miniconda/Miniconda3-latest-Linux-${anaconda_arch}.sh" -o "$installer"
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
failed_extensions=()
for extension in "${extensions[@]}"; do
  if ! sudo docker compose -f "$SCRIPT_DIR/docker-compose.yaml" exec -T --user abc code-server \
    /app/code-server/bin/code-server --install-extension "$extension"; then
    printf 'WARNING: Extension installation failed: %s\n' "$extension" >&2
    failed_extensions+=("$extension")
  fi
done
sudo docker compose -f "$SCRIPT_DIR/docker-compose.yaml" up -d

sudo docker compose -f "$SCRIPT_DIR/docker-compose.yaml" exec -T --user abc code-server \
  bash -lc 'test -x /config/anaconda3/bin/python && test -x /config/micromamba/bin/micromamba && ls -la /config/research-drive'
sudo docker compose -f "$SCRIPT_DIR/docker-compose.yaml" exec -T --user abc code-server /app/code-server/bin/code-server --list-extensions
if [ "${#failed_extensions[@]}" -gt 0 ]; then
  printf 'Deployment completed, but these extensions were not installed: %s\n' "${failed_extensions[*]}" >&2
  printf 'Install only extensions available through Open VSX; Marketplace-only extensions are unsupported in code-server.\n' >&2
fi
printf '\nDeployment complete. Open https://%s\n' "$DOMAIN"
```

Validate and run it without `sudo`:

```bash
cd "$HOME/VSCode" &&
bash -n deploy-vscode-research-drive.sh &&
chmod 700 deploy-vscode-research-drive.sh &&
./deploy-vscode-research-drive.sh
```

When asked `Reuse existing root-owned .env? [y/N]`, answer `y` to preserve the
existing browser password and Research Drive settings. Only `PUID` and `PGID`
are updated to match the dedicated account.

The first installation downloads a large Docker image, Anaconda, Python packages, and extensions. Do not interrupt it unless a command reports an error.

> Ubuntu allocates a free UID and GID when it creates the dedicated `codeserver`
> account and group. The installer reuses that account on later runs and aligns
> `.env`, Research Drive access, and `~/VSCode/config` with its actual IDs. The
> LinuxServer image's init maps its internal `abc` account to those same IDs.

## 4. Validation checklist

Run the following on the VM after successful deployment:

```bash
cd ~/VSCode
sudo systemctl status research-drive-rclone.service --no-pager
mountpoint /srv/code-server/research-drive
id codeserver
sudo docker compose exec -T --user abc code-server id
sudo -u codeserver touch /srv/code-server/research-drive/.code-server-write-test
sudo -u codeserver rm /srv/code-server/research-drive/.code-server-write-test
sudo docker compose exec --user abc code-server ls -la /config/research-drive
sudo docker compose exec --user abc code-server /config/anaconda3/bin/python --version
sudo docker compose exec --user abc code-server /config/anaconda3/bin/conda --version
sudo docker compose exec --user abc code-server /config/micromamba/bin/micromamba --version
sudo docker compose exec --user abc code-server /config/anaconda3/bin/jupyter kernelspec list
sudo docker compose exec --user abc code-server code-server --list-extensions
sudo docker compose config | awk '/DEFAULT_WORKSPACE:/ {print $2}'
```

The host `codeserver` and container `abc` should report the same numeric UID
and primary GID.

The final command must output:

```text
/config/research-drive
```

`jupyter kernelspec list` must include `anaconda-base`. Open only:

```text
https://YOUR_DOMAIN
```

The Explorer opens the Research Drive folder by default. In a notebook, choose:

```text
Python (Anaconda base)
```

### First-open prompts in code-server

On first opening the Research Drive workspace, code-server or the Python
extension can show prompts. These are expected:

- **Python interpreter:** select `/config/anaconda3/bin/python`, or select the
  **Python (Anaconda base)** kernel in a notebook. Python is already installed
  in the container; this prompt only selects the interpreter for the workspace.
- **uv:** `uv` is an optional Python package and environment manager. It is not
  required because this deployment provides Conda and Micromamba. Select **Not
  now** or dismiss the prompt unless `uv` is explicitly wanted for a project.
- **Workspace Trust / Allow access:** the mounted Research Drive is project
  content from a shared location. Select **Trust** or **Allow** only when the
  folder and its contents are trusted. Workspace Trust controls whether VS Code
  permits extensions and workspace tasks to execute project code.

## 5. Operations and upgrades

### Compose changes

Changing `docker-compose.yaml` does not update an already-running container. Verify the configured workspace and recreate code-server:

```bash
cd ~/VSCode
grep DEFAULT_WORKSPACE docker-compose.yaml
sudo docker compose up -d --force-recreate code-server
```

This replaces only the code-server container. It preserves `./config`, the Research Drive mount, and Caddy volumes.

### Additional packages

Use the code-server browser terminal:

```bash
/config/anaconda3/bin/conda install -n base PACKAGE_NAME
/config/micromamba/bin/micromamba create -y -n PROJECT_ENV python=3.12 ipykernel
/config/micromamba/bin/micromamba run -n PROJECT_ENV python -m ipykernel install --user --name PROJECT_ENV --display-name 'Python (PROJECT_ENV)'
```

## 6. Troubleshooting

### `useradd: UID 499999 is not unique`

Replace the old VM script with the full script in [section 3](#3-create-the-interactive-deployment-script)
and rerun it, answering `y` to reuse `.env`. V08 does not request UID `499999`.
It leaves the existing owner untouched and reuses the `codeserver` group if a
previous attempt already created it. Do not delete or renumber another account
or set `PUID` or `PGID` to your SSH administrator's IDs.

### `Permission denied` for `/config` during Anaconda or extension installation

The LinuxServer image applies `PUID` and `PGID` during initialization. The
installer starts code-server and checks that `abc` has those IDs and can access
`/config` and the Research Drive before using `docker compose exec --user abc`
to provision it. Run provisioning in the initialized container, not in a
one-off container with `docker compose run`.

If an older installer stopped with an error such as `mkdir: cannot create
directory '/config/extensions'`, replace it with the script in
[section 3](#3-create-the-interactive-deployment-script). It repairs ownership
of the managed local `config` directory on every run. Answer `y` at the reuse
prompt to keep the root-owned `.env` and its browser password.

### Explorer is empty or a terminal refers to `/research-drive`

`/research-drive` is invalid. Confirm the bind mount and workspace value:

```bash
cd ~/VSCode
sudo docker compose exec --user abc code-server ls -la /config/research-drive
sudo docker compose config | awk '/DEFAULT_WORKSPACE:/ {print $2}'
```

Both checks must use `/config/research-drive`. Close browser tabs containing `?folder=research-drive/`, then reopen only `https://YOUR_DOMAIN`.

### Research Drive mount failure

First [test the Research Drive credentials in `.env`](#test-the-research-drive-credentials-in-env)
to separate a WebDAV authentication failure from a mount problem. If the test
passes, inspect the service:

```bash
sudo systemctl status research-drive-rclone.service --no-pager
sudo journalctl -u research-drive-rclone.service -n 100 --no-pager
```

Confirm that the shared link is still active and editable. Do not share credentials or link tokens in logs or screenshots.

### Kernel or extension is missing

Verify installations:

```bash
cd ~/VSCode
sudo docker compose exec --user abc code-server /config/anaconda3/bin/jupyter kernelspec list
sudo docker compose exec --user abc code-server code-server --list-extensions
```

Some extensions can be unavailable from the registry, blocked by policy, or require a separate sign-in. Resolve the reported extension-specific error rather than installing an unverified package.

### GitHub Copilot and Data Wrangler are unavailable in code-server

Older copies of the installer report `Extension not found` for `GitHub.copilot`
and `ms-toolsai.datawrangler` because neither extension is available through
Open VSX. These warnings do not block deployment. V08 no longer attempts to
install either extension in the browser editor. If deployment already completed,
there is no need to rerun the installer just to clear these warnings.

Use [Windows VS Code with Remote - SSH](#alternative-approach--remote-ssh)
for these features instead:

- **GitHub Copilot:** [Sign in](https://code.visualstudio.com/docs/setup/copilot)
  with a GitHub account that has Copilot access.
- **Data Wrangler:** The [Remote SSH installer](#required-vs-code-extensions-for-remote-ssh)
  installs Data Wrangler on the VM. Select a Python environment in the
  SSH-connected window; the browser container's `/config/anaconda3` is separate.

### Foundry Toolkit is unavailable in code-server

Foundry Toolkit for VS Code uses the extension ID
`ms-windows-ai-studio.windows-ai-studio`. It is distributed through the official
Microsoft Visual Studio Marketplace, not the Open VSX registry used by
code-server. The former `ms-ai-foundry.vscode-ai-foundry` ID is obsolete and is
not included in this installer.

There is no supported code-server script change that installs Foundry Toolkit.
Leave the obsolete extension ID out; there is no replacement ID for Open VSX.

Do not add the .NET Runtime to the Dockerfile for this purpose: it cannot make
a Marketplace-only extension available through Open VSX. Do not configure
`EXTENSIONS_GALLERY` to use the Microsoft Marketplace, and do not install an
unofficial or unverified VSIX package. Both approaches are outside the supported
and compliant code-server deployment model.

### Primary Foundry Toolkit solution: official VS Code with Remote - SSH

Follow the [Remote - SSH setup](#alternative-approach--remote-ssh), then
[set up Foundry Toolkit in the SSH window](#optional-foundry-toolkit).
The Remote - SSH installer mounts its workspace at `/srv/research-drive`,
separate from the browser deployment at `/srv/code-server/research-drive`.

Foundry deployments are not automatically listed in the GitHub Copilot model
picker. That picker is for GitHub Copilot models; use Foundry Toolkit's own
Model Playground or agent workflow for Foundry deployments.

### Browser-only alternative: application calling a Foundry deployment

If a local desktop VS Code client and Remote - SSH are not acceptable, keep
using browser code-server and create an application in the Research Drive that
calls an existing Foundry model deployment. This is the supported browser-only
approach; it uses the Foundry API, not the Foundry Toolkit extension.

The application runs from code-server on the VM and can use a deployed model
such as `gpt-5.6-terra`. It requires a Foundry project endpoint and an approved
authentication method. Prefer Microsoft Entra ID with a managed identity or
workload identity. Do not place API keys in notebooks, source code, screenshots,
or the shared Research Drive.

At a high level:

1. Create a project folder below `/config/research-drive` in browser code-server.
2. Create a Python virtual environment or Conda environment for the application.
3. Configure the project endpoint and deployment name as environment variables
   outside version control.
4. Authenticate with Microsoft Entra ID or a protected secret store.
5. Call the deployed Foundry model with the supported Azure AI Foundry or Azure
   OpenAI SDK.
6. Run and use the application from browser code-server.

This route provides model access on the VM, but it does not make those models
appear in the GitHub Copilot Chat model picker.

## Alternative approach — Remote SSH

Connect from **Windows VS Code Desktop** to an Ubuntu 24.04 SRC VM using an
SSH account with `sudo` access. VS Code installs its matching server on the VM
automatically. This setup does not install or reconfigure SSH, Docker, or
code-server. It uses a separate, boot-persistent Research Drive mount for the
SSH user who runs the installer. Use an **Upload and edit** share link if you
need to save changes back to Research Drive.

### Remote SSH step by step

If the bottom-left corner of VS Code already shows **SSH:** for your Ubuntu VM,
start at **step 5**.

| Step | Where | What to do |
| --- | --- | --- |
| 1 | Windows | Install and open [official VS Code Desktop](https://code.visualstudio.com/download), not code-server in your browser. |
| 2 | Windows VS Code | Press `Ctrl+Shift+X` and install Microsoft's [Remote - SSH](https://marketplace.visualstudio.com/items?itemName=ms-vscode-remote.remote-ssh) extension. |
| 3 | Trusted Ubuntu VM console and local Windows PowerShell | On your first connection, [verify the VM's SSH host fingerprint](#first-ssh-connection-verify-and-save-the-host). If already verified, skip to step 4. |
| 4 | Windows VS Code | Run **Remote-SSH: Connect to Host...**. Select your saved host or enter `USER@VM_HOST` without `ssh`. Choose **Linux** if prompted, then wait for VS Code Server to install. The bottom-left status bar should show **SSH:** followed by the saved host name or address. |
| 5 | Copy from local Windows PowerShell; run in the Ubuntu terminal in the SSH window | [Copy and run the installer](#copy-and-run-the-installer) **without `sudo`**. When prompted, enter the full Research Drive share link and its share password. Wait for `Research Drive mount OK: /srv/research-drive` and `VS Code extensions OK`. |
| 6 | SSH-connected VS Code window | Select **File > Open Folder**, enter `/srv/research-drive`, and confirm. This opens the shared folder in Explorer. You do not need to open `~/vscode-workspace` first. |
| 7 | Ubuntu terminal in the SSH window | Run `code --list-extensions` to see the [required extensions](#required-vs-code-extensions-for-remote-ssh) installed on the SSH host. No manual installation is needed. |
| 8 | SSH-connected VS Code window | Run **Python: Select Interpreter** and choose the full interpreter path printed by the script (`~/miniconda3/bin/python` on the VM). In a notebook, use **Select Kernel > Select Another Kernel...** and choose **Python (Miniconda - Remote SSH)** under **Jupyter Kernels**, or select the same interpreter under **Python Environments**. |

### Copy and run the installer

Save [setup-src-remote-vscode.sh](./setup-src-remote-vscode.sh) on Windows, or
paste the [full script](#setup-src-remote-vscodesh) into
`~/setup-src-remote-vscode.sh` on Ubuntu and skip the PowerShell copy step.
To copy from **local Windows PowerShell**, go to the folder where you saved the
script, replace `USER@VM_HOST` with your working SSH login, and run:

```powershell
scp .\setup-src-remote-vscode.sh "USER@VM_HOST:setup-src-remote-vscode.sh"
```

In the **Ubuntu terminal in the SSH-connected VS Code window**, confirm the
account and VM:

```bash
whoami
hostname -s
```

The installer uses the account reported by `whoami`, not a hardcoded username.
Run it **without `sudo`** in this VS Code terminal, not in a plain SSH session.
It needs the remote `code` command to install extensions. Use the path where
you saved the script:

```bash
bash -n "$HOME/setup-src-remote-vscode.sh" &&
bash "$HOME/setup-src-remote-vscode.sh"
```

If you saved it in `~/vscode-workspace`, use
`$HOME/vscode-workspace/setup-src-remote-vscode.sh` instead.

The script reuses existing rclone, `~/miniconda3`, and Micromamba installations
where present, installs missing prerequisites, and registers a notebook kernel
with `ipykernel`. When Micromamba is in `~/.local/bin`, the installer adds that
directory to `PATH` in your Ubuntu user's `~/.bashrc` once. Open a **new Bash
terminal** in the SSH window before running the checks below.

If you already ran an older installer, replace the copy on the VM and rerun it
from the folder where you saved it. Do not use `--update` unless you want to
change the Research Drive share link or password.

The installer tests WebDAV before saving credentials. Both inputs are hidden;
leave the password blank only for a share with no password. It stores the link
and rclone-obscured password in `~/.config/src-remote-vscode/.env` and creates a
private `rclone.conf` there for the mount. These files are mode `600`; obscuring
is reversible, not encryption. Keep them out of Git and Research Drive. These
are not the browser login or the CLI-only test settings.

### Required VS Code extensions for Remote SSH

The installer adds any missing extensions from the official VS Code
Marketplace and verifies all 19 on the SSH host. It does not reinstall
extensions that are already present. This list is for Remote SSH, not for
browser code-server or its Open VSX registry. The **Remote - SSH** extension
itself is installed on Windows in step 2.

| Marketplace extension ID | Purpose |
| --- | --- |
| `bierner.markdown-preview-github-styles` | GitHub-style Markdown preview |
| `christian-kohler.npm-intellisense` | npm package import completion |
| `jithurjacob.nbpreviewer` | Jupyter notebook preview |
| `ms-azuretools.vscode-azure-github-copilot` | Azure tools for GitHub Copilot |
| `ms-azuretools.vscode-azure-mcp-server` | Azure MCP Server integration |
| `ms-azuretools.vscode-azureresourcegroups` | Azure resource management |
| `ms-python.debugpy` | Python debugging |
| `ms-python.pylint` | Python linting |
| `ms-python.python` | Python language and interpreter integration |
| `ms-python.vscode-pylance` | Python IntelliSense and type analysis |
| `ms-python.vscode-python-envs` | Python environment management |
| `ms-toolsai.datawrangler` | Data exploration and preparation |
| `ms-toolsai.jupyter` | Jupyter notebook editing and execution |
| `ms-toolsai.jupyter-keymap` | Jupyter keyboard shortcuts |
| `ms-toolsai.jupyter-renderers` | Rich notebook output rendering |
| `ms-toolsai.vscode-jupyter-cell-tags` | Notebook cell tags |
| `ms-toolsai.vscode-jupyter-slideshow` | Notebook slideshow metadata |
| `ms-windows-ai-studio.windows-ai-studio` | Foundry Toolkit |
| `ritwickdey.liveserver` | Live preview of web files |

If the installer reports missing extensions, check the Marketplace error or
your organization's extension policy, then rerun it in the SSH window.

### Verify or update Research Drive

In the **new Bash terminal** in the Remote SSH window, activate Conda `base`,
enter the mounted workspace, and check Micromamba:

```bash
source "$HOME/miniconda3/etc/profile.d/conda.sh" &&
conda activate base &&
cd /srv/research-drive &&
micromamba --version
```

The prompt may look like this on the example VM (do not type it):

```text
(base) rvanderwil@vscubuntu:/srv/research-drive$
```

On another VM, `whoami` shows your username and `hostname -s` shows the short
VM name. `(base)` means the Conda `base` environment is active.

Verify the mount **without `sudo`**. A successful listing confirms read access,
not permission to upload or edit.

```bash
systemctl is-active src-remote-vscode-research-drive.service
findmnt --mountpoint /srv/research-drive
ls -A /srv/research-drive
```

| If you need to... | On the Ubuntu VM |
| --- | --- |
| Check or repair the setup with the saved link | Run `bash "$HOME/setup-src-remote-vscode.sh"` again. |
| Replace the share link or password | Close files using the mount and run `bash "$HOME/setup-src-remote-vscode.sh" --update`. If WebDAV rejects the new credentials, the saved settings and existing mount are left unchanged. |
| Investigate a mount failure after WebDAV succeeds | Run `sudo systemctl status src-remote-vscode-research-drive.service --no-pager` and `sudo journalctl -u src-remote-vscode-research-drive.service -n 50 --no-pager`. Do not share unredacted logs. |
| Resolve `401 Unauthorized` | Check the full shared-folder link and its **share password**, not your SURF account or code-server password. Then rerun with `--update`. |

### Optional: Foundry Toolkit

The installer adds [Foundry Toolkit for VS Code](https://marketplace.visualstudio.com/items?itemName=ms-windows-ai-studio.windows-ai-studio)
to the SSH host. To use it, check `dotnet --list-runtimes` in the Ubuntu terminal
and install the [required .NET runtime on Ubuntu](https://learn.microsoft.com/dotnet/core/install/linux-ubuntu-install)
if missing. In the SSH-connected window, open the toolkit, sign in, select your existing Foundry project
(for example, `llm-foundry`), and test a deployed model in **Model Playground**.

### First SSH connection: verify and save the host

**If SSH already works and you verified this VM's fingerprint, skip straight
to the Windows VS Code Command Palette.** You do not need to run either
terminal command again or add a new host entry.

| Where | What to do |
| --- | --- |
| Trusted Ubuntu VM console | For an ED25519 host key, run `sudo ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub` to get the expected fingerprint. If you do not have console access, ask your VM administrator for it instead. |
| Local Windows PowerShell | Run `ssh USER@VM_HOST`, using your Ubuntu username and the VM's hostname or IP. Standalone PowerShell or a **local** VS Code PowerShell terminal both work. If SSH asks you to trust the host, type `yes` only if the fingerprint and key type match. |
| Windows VS Code Command Palette | Press `Ctrl+Shift+P` and choose **Remote-SSH: Connect to Host...**. Select your saved host or enter `USER@VM_HOST` **without** `ssh`. **Add New SSH Host...** is only for saving the connection. |

**Verify the VM's identity.** The host fingerprint identifies the SSH server,
not your Ubuntu account or your own SSH key. Comparing it against a trusted
source helps prevent sending your login credentials to the wrong server.
Get the expected fingerprint from your VM administrator or from the VM's
trusted SURF Research Cloud console. For an `ED25519` prompt, run this on
that console, not in an SSH connection you have not yet verified:

```bash
sudo ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub
```

In **Windows PowerShell**, use your working SSH command, replacing `USER` and
`VM_HOST` with your Ubuntu username and the VM's verified hostname or IP:

```powershell
ssh USER@VM_HOST
```

At the first connection prompt, compare the `SHA256:...` fingerprint and key
type to the trusted values. Type `yes` only if they match. Windows OpenSSH
saves the accepted host key in `%USERPROFILE%\.ssh\known_hosts`. If you
previously accepted it without checking, verify the saved key against the
trusted fingerprint. If SSH warns that the host key changed, stop and confirm
the reason with your administrator before replacing the saved key.

**Save the connection in Windows VS Code.** This step is optional; you can
also enter `USER@VM_HOST` directly in **Remote-SSH: Connect to Host...**. To
save the host so it appears in the connection list:

1. In **local Windows VS Code**, press `Ctrl+Shift+P` and choose
   **Remote-SSH: Add New SSH Host...**.
2. Enter `ssh USER@VM_HOST` in the VS Code input box. Keep any SSH options
   from your working PowerShell command, such as a nonstandard port (`-p`).
3. Select `%USERPROFILE%\.ssh\config` when asked where to save it. This is
   the Windows user's SSH config file, named `config` with no extension.
   Do not enter these settings in the Ubuntu terminal, the deployment `.env`,
   or `known_hosts`.

To see or edit the saved entry, run **Remote-SSH: Open SSH Configuration File...**
in Windows VS Code and choose the same file. A basic entry looks like this:

```sshconfig
Host surf-ubuntu
    HostName VM_HOST
    User USER
```

`Host` is the name you select in VS Code, `HostName` is the VM address, and
`User` is your Ubuntu login. With this example, `ssh surf-ubuntu` in Windows
PowerShell uses the same saved connection. Do not put passwords or private
key contents in this file.

### Optional: Test a Research Drive share from the Ubuntu terminal

**Skip this for normal Remote SSH setup.** The [Remote SSH installer](#copy-and-run-the-installer)
already checks the share link and password and mounts Research Drive at
`/srv/research-drive`. You do not need to create or run this helper before or
after the installer.

Use [connect-research-drive.sh](./connect-research-drive.sh) to test a shared
folder separately when troubleshooting the share link or password. It checks
whether WebDAV can list the folder; it does not mount it in VS Code Explorer.
Save the linked file or copy the
[full script](#connect-research-drivesh) into `~/connect-research-drive.sh`
on Ubuntu. In the SSH-connected VS Code terminal, run
`rclone version` to check that rclone is installed, then run this from the
folder where you saved the script, without `sudo`:

```bash
bash connect-research-drive.sh
```

Paste the full share URL when prompted, then enter the **share password** (not
the code-server password). Both inputs are hidden. Press Enter for the password
only if the share has none. A successful directory listing is reported without
displaying file names. The script then saves `RD_SHARED_LINK` and `RD_PASSWORD`
in `~/.config/research-drive-cli/.env` on the VM, separate from the browser
installer's `.env`. The file is private (mode `600`), not encrypted; do not copy
it to Research Drive or commit it to Git.

Run the same command to test the saved credentials again, or add `--update`
to enter a different link or password. If WebDAV rejects the new credentials,
the saved ones are left unchanged. This check does not mount a folder in
Explorer or verify write access.

## Appendix A: Install the graphical VS Code app on Ubuntu itself

Use this option if you want the editor window to run inside the Ubuntu VM.
You can install the app over SSH, but you need an Ubuntu graphical session to
open it. For an SSH-only VM, use [Remote - SSH](#alternative-approach--remote-ssh)
instead.

| Step | What to do on the Ubuntu 24.04 x64 VM |
| --- | --- |
| 1 | Prepare the download tools: `sudo apt update && sudo apt install curl ca-certificates` |
| 2 | Download Microsoft's official x64 package to your home directory: `curl -fL https://update.code.visualstudio.com/latest/linux-deb-x64/stable -o "$HOME/vscode-amd64.deb"` |
| 3 | After the download succeeds, install it: `sudo apt install "$HOME/vscode-amd64.deb"` |
| 4 | Verify with `code --version`. Then open **Visual Studio Code** from Ubuntu's application menu in the graphical session. |

## Appendix B: Full Bash scripts

The browser deployment script, `deploy-vscode-research-drive.sh`, is already
shown in full in [section 3](#3-create-the-interactive-deployment-script). The
three standalone scripts below are reproduced verbatim. Copy only the contents
of the Bash block and save it under the filename shown.

### `prepare-vscode-docker.sh`

```bash
#!/usr/bin/env bash
set -euo pipefail

die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
package_installed() {
  [[ $(dpkg-query -W -f='${db:Status-Status}' "$1" 2>/dev/null) == installed ]]
}

(( EUID != 0 )) || die 'Run as the SSH administrator, not root.'
sudo -v

packages=()
if command -v docker >/dev/null; then
  sudo docker version || die 'Docker is installed, but the CLI or daemon is unavailable. Check the existing Docker setup before continuing.'
  if ! sudo docker compose version; then packages+=(docker-compose-v2); fi
  if ! sudo docker buildx version; then packages+=(docker-buildx); fi
  if ((${#packages[@]} == 0)); then
    printf '%s\n' 'Docker, Compose, and Buildx are ready. No packages were installed.'
    exit 0
  fi
  package_installed docker.io || die 'Docker is already installed from another source. Install the missing Compose or Buildx plugin from that same source.'
  for package in "${packages[@]}"; do
    if package_installed "$package"; then
      die "$package is installed but its plugin failed the check. Repair it before continuing."
    fi
  done
else
  if package_installed docker.io || [[ -x /snap/bin/docker ]] || sudo docker --version >/dev/null 2>&1; then
    die 'Docker already exists but is not available on your PATH. Fix the existing installation instead of reinstalling it.'
  fi
  packages=(docker.io)
  for package in docker-compose-v2 docker-buildx; do
    if ! package_installed "$package"; then packages+=("$package"); fi
  done
fi

source /etc/os-release
[[ ${ID:-} == ubuntu && ${VERSION_ID:-} == 24.04 ]] || die 'Automatic Docker package installation requires Ubuntu 24.04.'
for package in docker-ce docker-ce-cli docker-ce-rootless-extras containerd.io docker-compose-plugin docker-buildx-plugin podman-docker; do
  if package_installed "$package"; then
    die "Found $package. Resolve the existing container packages before installing Ubuntu's Docker packages."
  fi
done

printf 'Installing missing Ubuntu packages: %s\n' "${packages[*]}"
sudo apt-get update
sudo apt-get --no-remove install "${packages[@]}"
if [[ ${packages[0]} == docker.io ]]; then
  sudo systemctl enable --now docker
fi

sudo docker version
sudo docker compose version
sudo docker buildx version
printf '%s\n' 'Docker, Compose, and Buildx are ready.'
```

### `setup-src-remote-vscode.sh`

```bash
#!/usr/bin/env bash
set +x
set -euo pipefail
umask 077

die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

[[ $# -eq 0 || ( $# -eq 1 && $1 == --update ) ]] ||
  die 'Usage: bash setup-src-remote-vscode.sh [--update]'
(( EUID != 0 )) || die 'Run as your Ubuntu SSH user, without sudo.'
[[ -r /etc/os-release ]] || die 'Ubuntu 24.04 is required.'
# shellcheck source=/dev/null
. /etc/os-release
[[ $ID == ubuntu && $VERSION_ID == 24.04 && -d /run/systemd/system ]] ||
  die 'Run this on an Ubuntu 24.04 VM with systemd.'
ssh_user=$(whoami) || die 'Could not determine the current Ubuntu SSH account.'
vscode_cli=$(type -P code) &&
  vscode_cli=$(readlink -f -- "$vscode_cli") &&
  [[ $vscode_cli == */bin/remote-cli/code && -S ${VSCODE_IPC_HOOK_CLI:-} ]] ||
  die 'Run this from a new Bash terminal in the VS Code Remote SSH window, where code --list-extensions works.'

case $(uname -m) in
  x86_64) conda_arch=x86_64; mamba_arch=linux-64 ;;
  aarch64) conda_arch=aarch64; mamba_arch=linux-aarch64 ;;
  *) die 'The installer supports x86_64 and aarch64 Ubuntu VMs.' ;;
esac

config_dir="$HOME/.config/src-remote-vscode"
env_file="$config_dir/.env"
rclone_config="$config_dir/rclone.conf"
conda_dir="$HOME/miniconda3"
python="$conda_dir/bin/python"
micromamba="$HOME/.local/bin/micromamba"
mount_dir=/srv/research-drive
service=src-remote-vscode-research-drive.service
unit_file="/etc/systemd/system/$service"
unit_owner="# Managed by setup-src-remote-vscode.sh for UID $EUID"
mount_name=src-remote-vscode
mount_type="$mount_name fuse.rclone"

[[ $config_dir =~ ^/[A-Za-z0-9_./-]+$ ]] || die 'The home path contains unsupported characters.'
[[ ! -L $config_dir ]] || die "The private settings directory must not be a symlink: $config_dir"
install -d -m 700 -- "$config_dir"
exec 9< "$config_dir"
flock -n 9 || die 'Another setup is already running for this account.'
work_dir=$(mktemp -d -- "$config_dir/.setup.XXXXXXXX")
cleanup() {
  rm -f -- "$work_dir"/{settings,rclone.conf,unit,miniconda.sh,micromamba.tar.bz2,micromamba}
  rmdir -- "$work_dir"
}
trap cleanup EXIT

packages=()
command -v rclone >/dev/null || packages+=(rclone)
command -v fusermount3 >/dev/null || packages+=(fuse3)
command -v curl >/dev/null || packages+=(curl)
[[ -s /etc/ssl/certs/ca-certificates.crt ]] || packages+=(ca-certificates)
if [[ ! -x $micromamba ]] && ! command -v micromamba >/dev/null && ! command -v bzip2 >/dev/null; then
  packages+=(bzip2)
fi
sudo -v || die 'This SSH user needs sudo for package and mount service setup.'
if (( ${#packages[@]} )); then
  sudo apt-get update
  sudo apt-get install -y --no-install-recommends --no-remove "${packages[@]}"
fi
[[ -c /dev/fuse ]] || die 'FUSE is unavailable on this VM (/dev/fuse is missing).'
rclone_bin=$(type -P rclone) || die 'rclone is not available after prerequisite setup.'
[[ $rclone_bin =~ ^/[A-Za-z0-9_./-]+$ ]] || die 'The rclone path contains unsupported characters.'
for variable in "${!RCLONE_@}"; do unset "$variable"; done

obscured=''
if [[ ${1:-} == --update || ( ! -e $env_file && ! -L $env_file ) ]]; then
  IFS= read -rs -p 'Research Drive share URL (hidden): ' link || die 'No share URL was read.'
  printf '\n' >&2
  IFS= read -rs -p 'Share password (Enter if none): ' password || die 'No password input was read.'
  printf '\n' >&2
  [[ $password != *$'\r'* ]] || die 'The share password must be a single line.'
  if [[ -n $password ]]; then
    obscured=$("$rclone_bin" --config /dev/null obscure - <<< "$password" 2>/dev/null) ||
      die 'rclone could not prepare the share password.'
    [[ -n $obscured ]] || die 'rclone did not return an obscured password.'
  fi
  unset password
else
  [[ -f $env_file && ! -L $env_file && -O $env_file && $(stat -c '%a' -- "$env_file") == 600 ]] ||
    die 'Saved settings must be a private file owned by this account. Run with --update to replace them.'
  mapfile -t saved < "$env_file"
  if [[ ${#saved[@]} -ne 2 || ${saved[0]} != RD_SHARED_LINK=* || ${saved[1]} != RD_PASSWORD_OBSCURED=* ]]; then
    die 'Saved settings are invalid. Run with --update.'
  fi
  link=${saved[0]#RD_SHARED_LINK=}
  obscured=${saved[1]#RD_PASSWORD_OBSCURED=}
fi
[[ $link =~ ^https://hr\.data\.surf\.nl/s/([A-Za-z0-9_-]+)/?$ ]] ||
  die 'Use the full https://hr.data.surf.nl/s/... shared-folder link. Run with --update to replace it.'
token=${BASH_REMATCH[1]}
[[ $obscured =~ ^[A-Za-z0-9_-]*$ ]] || die 'Invalid obscured password. Run with --update.'

printf 'RD_SHARED_LINK=%s\nRD_PASSWORD_OBSCURED=%s\n' "$link" "$obscured" > "$work_dir/settings"
cat > "$work_dir/rclone.conf" <<EOF
[research-drive]
type = webdav
url = https://hr.data.surf.nl/public.php/webdav/
vendor = other
user = $token
pass = $obscured
EOF

printf 'Checking Research Drive WebDAV access...\n'
if error=$(timeout --kill-after=5s 60s "$rclone_bin" --config "$work_dir/rclone.conf" \
    lsf research-drive: --max-depth 1 --retries 1 --low-level-retries 1 \
    --contimeout 10s --timeout 20s 2>&1 >/dev/null); then
  printf 'WebDAV OK: the share can be listed.\n'
else
  status=$?
  case "$error" in
    *'401 Unauthorized'*) die 'WebDAV 401 Unauthorized. Check the full share link and share password; retry with --update.' ;;
    *'403 Forbidden'*) die 'WebDAV 403 Forbidden. Check that the share permits listing files.' ;;
    *'404 Not Found'*) die 'WebDAV 404 Not Found. Check that the shared folder still exists and retry with --update.' ;;
    *) die "WebDAV listing failed (exit $status). Check the VM network and share availability." ;;
  esac
fi

download() {
  curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
    --connect-timeout 15 --retry 3 --output "$1" "$2"
}

if [[ ! -e $conda_dir && ! -L $conda_dir ]]; then
  printf 'Installing Miniconda into %s...\n' "$conda_dir"
  download "$work_dir/miniconda.sh" "https://repo.anaconda.com/miniconda/Miniconda3-latest-Linux-${conda_arch}.sh"
  bash "$work_dir/miniconda.sh" -b -p "$conda_dir"
fi
[[ -x $conda_dir/bin/conda && -x $python ]] ||
  die "The Miniconda installation at $conda_dir is incomplete. Repair it before rerunning."
"$conda_dir/bin/conda" --version
"$python" --version
if ! "$python" -c 'import ipykernel' >/dev/null 2>&1; then
  printf 'Installing ipykernel for the Miniconda interpreter...\n'
  "$python" -m pip install ipykernel
fi
"$python" -m ipykernel install --user --name src-remote-vscode \
  --display-name 'Python (Miniconda - Remote SSH)'

if [[ ! -x $micromamba ]]; then
  if existing_mamba=$(type -P micromamba); then
    micromamba=$existing_mamba
  else
    printf 'Installing Micromamba into %s...\n' "${micromamba%/*}"
    download "$work_dir/micromamba.tar.bz2" "https://micro.mamba.pm/api/micromamba/$mamba_arch/latest"
    tar -xjOf "$work_dir/micromamba.tar.bz2" bin/micromamba > "$work_dir/micromamba"
    mkdir -p -- "${micromamba%/*}"
    install -m 755 -- "$work_dir/micromamba" "$micromamba"
  fi
fi
"$micromamba" --version

configure_micromamba_path() {
  local bashrc="$HOME/.bashrc"
  if [[ -e $bashrc || -L $bashrc ]]; then
    [[ -f $bashrc ]] || die "Cannot update $bashrc: it is not a regular file."
    if grep -Fxq -- '# VS Code Remote SSH: Micromamba PATH' "$bashrc"; then
      return 0
    elif (( $? != 1 )); then
      die "Could not read $bashrc to configure Micromamba."
    fi
  fi
  cat >> "$bashrc" <<'EOF' || die "Could not update $bashrc for Micromamba."

# VS Code Remote SSH: Micromamba PATH
case ":${PATH-}:" in
  *":$HOME/.local/bin:"*) ;;
  *) export PATH="$HOME/.local/bin${PATH:+:$PATH}" ;;
esac
EOF
}

if [[ $micromamba == "$HOME/.local/bin/micromamba" ]]; then
  configure_micromamba_path
  printf 'Open a new Bash terminal and run micromamba --version.\n'
fi

mounted_source() {
  findmnt --raw --noheadings --nocanonicalize --output SOURCE,FSTYPE --mountpoint "$mount_dir"
}

if [[ -e $unit_file || -L $unit_file ]]; then
  [[ -f $unit_file && ! -L $unit_file ]] && grep -Fxq -- "$unit_owner" "$unit_file" ||
    die "The existing $service is not managed by this installer for this account. It was not changed."
fi

group=$(id -g)
if current_mount=$(mounted_source); then
  [[ $current_mount == "$mount_type" && -f $unit_file ]] ||
    die "$mount_dir is already mounted by another setup. It was not changed."
elif [[ -e $mount_dir || -L $mount_dir ]]; then
  [[ -d $mount_dir && ! -L $mount_dir && -O $mount_dir && $(stat -c '%a' -- "$mount_dir") == 700 ]] ||
    die "$mount_dir exists but is not a private directory owned by this SSH user. It was not changed."
  contents=$(find "$mount_dir" -mindepth 1 -maxdepth 1 -printf x -quit) || die "Cannot check $mount_dir."
  [[ -z $contents ]] || die "$mount_dir contains local files. Move them somewhere safe before mounting."
else
  sudo install -d -o "$EUID" -g "$group" -m 700 -- "$mount_dir"
fi

# Isolate cached uploads when the link changes to a different share.
cache_key=$(printf '%s' "$token" | sha256sum)
cache_dir="$config_dir/cache/${cache_key%% *}"
install -d -m 700 -- "$cache_dir"
cat > "$work_dir/unit" <<EOF
$unit_owner
[Unit]
Description=SURF Research Drive mount for VS Code Remote SSH
Wants=network-online.target
After=network-online.target
RequiresMountsFor=$config_dir

[Service]
Type=notify
User=$EUID
Group=$group
UMask=0077
ExecStart=$rclone_bin --config $rclone_config mount research-drive: $mount_dir --devname $mount_name --umask 077 --cache-dir $cache_dir --vfs-cache-mode writes --dir-cache-time 1m --poll-interval 0
TimeoutStartSec=75s
Restart=on-failure
RestartSec=5s

[Install]
WantedBy=multi-user.target
EOF

update_config=0
if [[ ! -f $rclone_config || -L $rclone_config || ! -O $rclone_config || $(stat -c '%a' -- "$rclone_config") != 600 ]] ||
   ! cmp -s -- "$work_dir/rclone.conf" "$rclone_config"; then
  update_config=1
fi
update_unit=0
if ! cmp -s -- "$work_dir/unit" "$unit_file"; then
  update_unit=1
fi

# Stop before replacing mount settings so an interrupted run cannot leave the old share mounted.
if (( update_config || update_unit )) && [[ -f $unit_file ]]; then
  sudo systemctl stop "$service" || die "Could not stop $service. The saved settings were not changed."
fi
if (( update_config )); then
  mv -fT -- "$work_dir/rclone.conf" "$rclone_config"
fi
if (( update_unit )); then
  sudo install -m 644 -- "$work_dir/unit" "$unit_file"
fi
mv -fT -- "$work_dir/settings" "$env_file"

can_list_mount() {
  [[ $(mounted_source) == "$mount_type" ]] &&
    timeout --kill-after=5s 40s ls -AU -- "$mount_dir" >/dev/null 2>&1 &&
    [[ $(mounted_source) == "$mount_type" ]]
}

install_vscode_extensions() {
  local installed extension
  local -a extensions=(
    bierner.markdown-preview-github-styles
    christian-kohler.npm-intellisense
    jithurjacob.nbpreviewer
    ms-azuretools.vscode-azure-github-copilot
    ms-azuretools.vscode-azure-mcp-server
    ms-azuretools.vscode-azureresourcegroups
    ms-python.debugpy
    ms-python.pylint
    ms-python.python
    ms-python.vscode-pylance
    ms-python.vscode-python-envs
    ms-toolsai.datawrangler
    ms-toolsai.jupyter
    ms-toolsai.jupyter-keymap
    ms-toolsai.jupyter-renderers
    ms-toolsai.vscode-jupyter-cell-tags
    ms-toolsai.vscode-jupyter-slideshow
    ms-windows-ai-studio.windows-ai-studio
    ritwickdey.liveserver
  )
  local -a install_args=() missing=()
  installed=$("$vscode_cli" --list-extensions) || die 'Could not list VS Code extensions on the SSH host.'
  for extension in "${extensions[@]}"; do
    if ! grep -Fixq -- "$extension" <<< "$installed"; then
      install_args+=(--install-extension "$extension")
    fi
  done

  if (( ${#install_args[@]} )); then
    printf 'Installing missing VS Code extensions on the SSH host...\n'
    "$vscode_cli" "${install_args[@]}" || die 'VS Code extension installation failed. Check the output above and rerun the installer.'
    installed=$("$vscode_cli" --list-extensions) || die 'Could not verify VS Code extensions on the SSH host.'
    # The remote CLI can return success even when an extension was not installed.
    for extension in "${extensions[@]}"; do
      if ! grep -Fixq -- "$extension" <<< "$installed"; then
        missing+=("$extension")
      fi
    done
    if (( ${#missing[@]} )); then
      die "Missing VS Code extensions on the SSH host: ${missing[*]}. Check the Marketplace or extension policy, then rerun the installer."
    fi
  fi
  printf 'VS Code extensions OK: %s required extensions installed on the SSH host.\n' "${#extensions[@]}"
}

printf 'Checking the Research Drive mount as %s...\n' "$ssh_user"
if (( update_config || update_unit )) || ! systemctl is-active --quiet "$service" || ! can_list_mount; then
  sudo systemctl daemon-reload
  sudo systemctl restart "$service" ||
    die "The mount did not start. Inspect it on the VM: sudo systemctl status $service --no-pager"
  can_list_mount || die "The share passed WebDAV, but $mount_dir could not be listed. Inspect: sudo journalctl -u $service -n 50 --no-pager"
fi
sudo systemctl enable "$service" || die 'Research Drive can be listed, but enabling the mount at boot failed.'

printf 'Research Drive mount OK: %s\n' "$mount_dir"
printf 'VS Code interpreter: %s\n' "$python"
printf 'Notebook kernel: Python (Miniconda - Remote SSH)\n'
install_vscode_extensions
```

### `connect-research-drive.sh`

**Optional troubleshooting only.** Skip this script for normal Remote SSH
setup. It tests share credentials without mounting Research Drive; the
[Remote SSH installer](#setup-src-remote-vscodesh) already checks and mounts
the share.

```bash
#!/usr/bin/env bash
set +x
set -euo pipefail
umask 077

die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

[[ $# -eq 0 || ( $# -eq 1 && $1 == --update ) ]] ||
  die 'Usage: bash connect-research-drive.sh [--update]'
(( EUID != 0 )) || die 'Run as your Ubuntu user, without sudo.'
command -v rclone >/dev/null || die 'rclone is required. Install it on the Ubuntu VM first.'

config_dir="$HOME/.config/research-drive-cli"
env_file="$config_dir/.env"
save=0
if [[ ${1:-} == --update || ! -e $env_file ]]; then
  save=1
  IFS= read -rs -p 'Research Drive share URL (hidden): ' link || die 'No share URL was read.'
  printf '\n' >&2
  IFS= read -rs -p 'Share password (Enter if none): ' password || die 'No password input was read.'
  printf '\n' >&2
else
  mapfile -t saved < "$env_file" || die 'Could not read the saved .env.'
  [[ ${#saved[@]} -eq 2 && ${saved[0]} == RD_SHARED_LINK=\"*\" &&
     ${saved[1]} == RD_PASSWORD=\"*\" ]] || die 'Invalid saved .env. Run this script with --update.'
  link=${saved[0]#RD_SHARED_LINK=\"}
  link=${link%\"}
  password=${saved[1]#RD_PASSWORD=\"}
  password=${password%\"}
  password=${password//\\\"/\"}
  password=${password//\\\\/\\}
fi

[[ $link =~ ^https://hr\.data\.surf\.nl/s/([A-Za-z0-9_-]+)/?$ ]] ||
  die 'Enter the full https://hr.data.surf.nl/s/... shared-folder link.'
token=${BASH_REMATCH[1]}
[[ $password != *$'\r'* ]] || die 'The share password must be a single line.'

for variable in "${!RCLONE_@}"; do unset "$variable"; done
obscured=''
if [[ -n $password ]]; then
  obscured=$(rclone --config /dev/null obscure - <<< "$password") ||
    die 'rclone could not prepare the share password.'
fi

status=0
error=$(
  RCLONE_CONFIG_RD_TYPE=webdav \
  RCLONE_CONFIG_RD_URL=https://hr.data.surf.nl/public.php/webdav/ \
  RCLONE_CONFIG_RD_VENDOR=other \
  RCLONE_CONFIG_RD_USER="$token" \
  RCLONE_CONFIG_RD_PASS="$obscured" \
    rclone --config /dev/null lsf rd: --max-depth 1 --retries 1 \
      --contimeout 10s --timeout 20s 2>&1 >/dev/null
) || status=$?
if (( status != 0 )); then
  case "$error" in
    *'401 Unauthorized'*) die 'WebDAV 401 Unauthorized. Check the share link and password, then retry with --update.' ;;
    *'403 Forbidden'*) die 'WebDAV 403 Forbidden. Check that the share permits listing files.' ;;
    *'404 Not Found'*) die 'WebDAV 404 Not Found. Check that the share still exists and the link is correct.' ;;
    *) die "WebDAV listing failed (rclone exit $status). Check the VM network and share availability." ;;
  esac
fi

if (( save )); then
  install -d -m 700 -- "$config_dir"
  tmp=$(mktemp -- "$config_dir/.env.XXXXXX")
  trap 'rm -f -- "$tmp"' EXIT
  escaped=${password//\\/\\\\}
  escaped=${escaped//\"/\\\"}
  printf 'RD_SHARED_LINK="%s"\nRD_PASSWORD="%s"\n' "$link" "$escaped" > "$tmp"
  mv -fT -- "$tmp" "$env_file"
  printf 'Credentials saved in %s\n' "$env_file"
fi
printf 'Research Drive connection OK: the share can be listed.\n'
```
