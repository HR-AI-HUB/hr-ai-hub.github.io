# Dockerized code-server with Python, Anaconda, Micromamba, and SURF Research Drive

Version: V07 - 19 December 2026.

This guide is an incremental replacement for V06. It keeps the complete V05 deployment while removing unsupported Foundry Toolkit automation from code-server. It deploys Dockerized code-server on the required Ubuntu 24.04 SRC VM, mounts a writable SURF Research Drive shared link, installs persistent Anaconda and Micromamba installations, registers an Anaconda base Jupyter kernel, and installs the requested code-server-compatible extensions.

The primary Foundry workflow uses official desktop Visual Studio Code as the client and connects to the SRC VM through Remote - SSH. This installs and runs the remote Foundry Toolkit components and workspace on the VM, while the local computer provides only the VS Code user interface. Browser code-server remains available for Open VSX-compatible extensions.

Anaconda, Micromamba, Jupyter, and extensions are installed **inside the code-server container**. Their data is stored under `/config`, which is persistent because Compose bind-mounts `~/VSCode/config` there. Extensions are installed only when available through code-server's Open VSX registry. GitHub Copilot and other Marketplace-only extensions are not guaranteed to install in code-server.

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

- Create the VM from the mandatory SRC catalog item **`TINY-24.04-BBB-4.0`**.
- Use Ubuntu 24.04 with `sudo`, Docker, and Docker Compose installed.
- Ensure the public SRC FQDN resolves to the VM and inbound TCP ports `80` and `443` are available.
- Use a SURF Research Drive shared link with **Upload and edit** permission.
- Allow at least 10 GB free disk space beyond project data.
- Allow outbound access to Docker images, Anaconda, conda-forge, Open VSX, and extension services.

> A code-server user can modify or delete files in the writable shared folder. Use a dedicated shared link with the smallest appropriate scope.

## 2. Security model

The installer prompts only for values that must be entered manually:

- `RD_SHARED_LINK`
- `RD_PASSWORD`
- `DOMAIN`

It generates `CODE_SERVER_PASSWORD` automatically with OpenSSL and writes it
internally to the VM's root-owned `.env`; it never prompts the end user to
enter a browser password. The installer does not print the generated password.
Before the first browser login, the end user retrieves it directly from `.env`
with `sudo`, then copy/pastes it into the code-server login form:

```bash
cd ~/VSCode
sudo awk -F= '/^CODE_SERVER_PASSWORD=/{print $2}' .env
```

Run this only in a private terminal session. Do not share the terminal screen,
copy its output into chat, or leave the password in terminal scrollback. Store
it in an approved password manager after logging in.

### REQUIRED SECRETS FORMAT |  `.env` structure

After the installer completes, `~/VSCode/.env` has this structure. The values
shown as `REDACTED` are placeholders only; do not replace the generated file
with this example and do not disclose the actual values.

```dotenv
# SURF Research Drive public shared link. Do not put credentials in this URL.
RD_SHARED_LINK='https://hr.data.surf.nl/s/REDACTED_SHARE_TOKEN'
RD_PASSWORD='REDACTED_OR_EMPTY'

# Dedicated service account and host-side rclone paths.
CODE_SERVER_USER='codeserver'
RD_MOUNT_DIR='/srv/code-server/research-drive'
RD_CACHE_DIR='/srv/code-server/rclone-cache'

# Code Server
PUID=499999
PGID=499998
TZ='Europe/Amsterdam'
CODE_SERVER_PASSWORD='REDACTED_AUTOMATICALLY_GENERATED_PASSWORD'

# CO domain name at src.surf-hosted.nl
DOMAIN='YOUR_VM.YOUR_CO.src.surf-hosted.nl'
```

The only safe verification command displays permissions, not secrets:

```bash
cd ~/VSCode
sudo stat -c '%U:%G %a %n' .env
```

Expected output includes `root:root 600`. Do not use `cat .env` on a shared
screen or record it in shell logs. If the browser password is lost, generate a
replacement on the VM, edit the root-owned `.env`, and recreate code-server:

```bash
cd ~/VSCode
openssl rand -base64 32
sudo nano .env
sudo docker compose up -d --force-recreate code-server
```

Do not commit `.env`, copy it to notebooks, include it in screenshots, or paste it into support requests.

## 3. Create the interactive deployment script

On the VM, create the deployment directory and script:

```bash
mkdir -p ~/VSCode
cd ~/VSCode
nano deploy-vscode-research-drive.sh
```

Paste only this script into Nano, save, and exit:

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
else
  RD_SHARED_LINK="$(prompt_required 'SURF Research Drive shared link URL')"
  [[ "$RD_SHARED_LINK" =~ ^https://hr\.data\.surf\.nl/s/[A-Za-z0-9_-]+$ ]] || die 'Invalid shared-link URL'
  read -r -s -p 'SURF Research Drive password (empty if none): ' RD_PASSWORD
  printf '\n'
  command -v openssl >/dev/null || die 'OpenSSL is required to generate the code-server password'
  CODE_SERVER_PASSWORD="$(openssl rand -base64 32)"
  DOMAIN="$(prompt_required 'Public SRC FQDN')"
  [[ "$DOMAIN" != *://* && "$DOMAIN" != */* ]] || die 'DOMAIN must be a hostname only'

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
PUID=499999
PGID=499998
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
[ "$PUID" = '499999' ] && [ "$PGID" = '499998' ] || die 'PUID/PGID must be 499999/499998'

if ! getent group 499998 >/dev/null; then sudo groupadd --gid 499998 "$SERVICE_USER"; fi
if ! id "$SERVICE_USER" >/dev/null 2>&1; then
  sudo useradd --system --uid 499999 --gid 499998 --create-home \
    --home-dir /var/lib/code-server --shell /usr/sbin/nologin "$SERVICE_USER"
fi
[ "$(id -u "$SERVICE_USER")" = '499999' ] || die 'codeserver UID mismatch'
[ "$(id -g "$SERVICE_USER")" = '499998' ] || die 'codeserver GID mismatch'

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
USER root
RUN apt-get update \
    && apt-get install -y --no-install-recommends bash bzip2 ca-certificates curl git tar \
    && rm -rf /var/lib/apt/lists/*
USER abc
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

# The LinuxServer image changes its internal abc account to PUID:PGID during
# container startup. Repair the managed bind mount ownership before startup;
# do not use `docker compose run`, which bypasses this initialization.
sudo install -d -m 0700 "$SCRIPT_DIR/config"
# This LinuxServer image runs code-server as abc (911:1001). PUID and PGID
# remain fixed host service-account identifiers for the Research Drive mount.
sudo chown -R 911:1001 "$SCRIPT_DIR/config"
sudo chmod 0700 "$SCRIPT_DIR/config"
sudo docker compose -f "$SCRIPT_DIR/docker-compose.yaml" up -d code-server
for _ in {1..30}; do
  if sudo docker compose -f "$SCRIPT_DIR/docker-compose.yaml" exec -T code-server \
    sh -lc 'test -w /config'; then
    break
  fi
  sleep 1
done
sudo docker compose -f "$SCRIPT_DIR/docker-compose.yaml" exec -T code-server \
  sh -lc 'test -w /config' || \
  die 'code-server did not become ready with a writable /config directory'

sudo docker compose -f "$SCRIPT_DIR/docker-compose.yaml" exec -T code-server \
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
  GitHub.copilot
  ms-toolsai.datawrangler
  ms-azuretools.vscode-docker
  ritwickdey.LiveServer
  bierner.markdown-preview-github-styles
  yzane.markdown-pdf
  bierner.markdown-mermaid
)
failed_extensions=()
for extension in "${extensions[@]}"; do
  if ! sudo docker compose -f "$SCRIPT_DIR/docker-compose.yaml" exec -T code-server \
    /app/code-server/bin/code-server --install-extension "$extension"; then
    printf 'WARNING: Extension installation failed: %s\n' "$extension" >&2
    failed_extensions+=("$extension")
  fi
done
sudo docker compose -f "$SCRIPT_DIR/docker-compose.yaml" up -d

sudo docker compose -f "$SCRIPT_DIR/docker-compose.yaml" exec -T code-server \
  bash -lc 'test -x /config/anaconda3/bin/python && test -x /config/micromamba/bin/micromamba && ls -la /config/research-drive'
sudo docker compose -f "$SCRIPT_DIR/docker-compose.yaml" exec -T code-server /app/code-server/bin/code-server --list-extensions
if [ "${#failed_extensions[@]}" -gt 0 ]; then
  printf 'Deployment completed, but these extensions were not installed: %s\n' "${failed_extensions[*]}" >&2
  printf 'Install only extensions available through Open VSX; Marketplace-only extensions are unsupported in code-server.\n' >&2
fi
printf '\nDeployment complete. Open https://%s\n' "$DOMAIN"
```

Validate and run it:

```bash
cd ~/VSCode
bash -n deploy-vscode-research-drive.sh
chmod 700 deploy-vscode-research-drive.sh
./deploy-vscode-research-drive.sh
```

The first installation downloads a large Docker image, Anaconda, Python packages, and extensions. Do not interrupt it unless a command reports an error.

> The deployment script repairs the ownership and permissions of its managed
> `~/VSCode/config` directory on every run. The LinuxServer image uses its
> internal `abc` account (`911:1001`) for that directory; the fixed
> `499999:499998` IDs remain the host `codeserver` service-account IDs used for
> the Research Drive mount. The same commands therefore work for both a fresh
> deployment and a rerun after a failed deployment.

## 4. Validation checklist

Run the following on the VM after successful deployment:

```bash
cd ~/VSCode
sudo systemctl status research-drive-rclone.service --no-pager
mountpoint /srv/code-server/research-drive
sudo -u codeserver touch /srv/code-server/research-drive/.code-server-write-test
sudo -u codeserver rm /srv/code-server/research-drive/.code-server-write-test
sudo docker compose exec code-server ls -la /config/research-drive
sudo docker compose exec code-server /config/anaconda3/bin/python --version
sudo docker compose exec code-server /config/anaconda3/bin/conda --version
sudo docker compose exec code-server /config/micromamba/bin/micromamba --version
sudo docker compose exec code-server /config/anaconda3/bin/jupyter kernelspec list
sudo docker compose exec code-server code-server --list-extensions
sudo docker compose config | awk '/DEFAULT_WORKSPACE:/ {print $2}'
```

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

### `Permission denied` for `/config` during Anaconda or extension installation

The LinuxServer image applies `PUID` and `PGID` when its normal service starts.
The installer starts that service before provisioning, rather than using
`docker compose run`, because `run` bypasses that initialization. If an older
copy of the script stopped with errors such as `mkdir: cannot create directory
'/config/extensions'`, replace it with the script in section 3 and rerun it.
At the reuse prompt, answer `y` so the existing root-owned `.env` and generated
password are retained.

The current installer repairs the ownership of its managed local `config`
directory on every run. Replace older versions of the deployment script with
the script in section 3, then use the same normal command sequence below. At
the reuse prompt, answer `y` to retain the existing root-owned `.env` and its
generated password:

```bash
cd ~/VSCode
bash -n deploy-vscode-research-drive.sh
chmod 700 deploy-vscode-research-drive.sh
./deploy-vscode-research-drive.sh
```

Do not use `docker compose run` for provisioning commands that write beneath
`/config`.

### Explorer is empty or a terminal refers to `/research-drive`

`/research-drive` is invalid. Confirm the bind mount and workspace value:

```bash
cd ~/VSCode
sudo docker compose exec code-server ls -la /config/research-drive
sudo docker compose config | awk '/DEFAULT_WORKSPACE:/ {print $2}'
```

Both checks must use `/config/research-drive`. Close browser tabs containing `?folder=research-drive/`, then reopen only `https://YOUR_DOMAIN`.

### Research Drive mount failure

```bash
sudo systemctl status research-drive-rclone.service --no-pager
sudo journalctl -u research-drive-rclone.service -n 100 --no-pager
```

Confirm that the shared link is still active and editable. Do not share credentials or link tokens in logs or screenshots.

### Kernel or extension is missing

Verify installations:

```bash
cd ~/VSCode
sudo docker compose exec code-server /config/anaconda3/bin/jupyter kernelspec list
sudo docker compose exec code-server code-server --list-extensions
```

Some extensions can be unavailable from the registry, blocked by policy, or require a separate sign-in. Resolve the reported extension-specific error rather than installing an unverified package.

### Foundry Toolkit is unavailable in code-server

Foundry Toolkit for VS Code uses the extension ID
`ms-windows-ai-studio.windows-ai-studio`. It is distributed through the official
Microsoft Visual Studio Marketplace, not the Open VSX registry used by
code-server. The former `ms-ai-foundry.vscode-ai-foundry` ID is obsolete and is
not included in this V06 installer.

There is no supported code-server script change that installs Foundry Toolkit.
The correct V06 script change is to remove the obsolete extension ID and not
replace it.

Do not add the .NET Runtime to the Dockerfile for this purpose: it cannot make
a Marketplace-only extension available through Open VSX. Do not configure
`EXTENSIONS_GALLERY` to use the Microsoft Marketplace, and do not install an
unofficial or unverified VSIX package. Both approaches are outside the supported
and compliant code-server deployment model.

### Primary Foundry Toolkit solution: official VS Code with Remote - SSH

Use official desktop Visual Studio Code as the client and connect it to the SRC
VM through Remote - SSH. This installs and runs the remote Foundry Toolkit
components on the VM while the local computer provides only the VS Code user
interface.

1. Install [Visual Studio Code](https://code.visualstudio.com/) on the local
   workstation.
2. Install the Microsoft **Remote - SSH** extension.
3. Connect to the SRC VM with the SSH administrator account.
4. Open the host-side shared workspace on the VM:

   ```text
   /srv/code-server/research-drive
   ```

5. In the remote VS Code window, install **Foundry Toolkit for VS Code** from
   the Microsoft Visual Studio Marketplace.
6. Open Foundry Toolkit, select the `llm-foundry` project, and use its deployed
   models through Model Playground or Foundry agent workflows.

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
