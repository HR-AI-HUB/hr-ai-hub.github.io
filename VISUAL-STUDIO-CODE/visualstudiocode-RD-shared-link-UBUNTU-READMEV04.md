# Dockerized code-server with a writable SURF Research Drive shared link

Version: V04 - 16 December 2026.

This is a self-contained deployment guide for Dockerized code-server on Ubuntu with one **write-enabled** SURF Research Drive public shared link. It builds code-server and its Caddy HTTPS proxy with Docker Compose, mounts the shared link on the Ubuntu host with `rclone`, and exposes that mount read/write in code-server.

> Use a dedicated shared link or a dedicated service account with only the required project-folder permissions. A user who can log in to code-server can modify or delete files in the mounted shared folder.

## Architecture

```text
SURF Research Drive shared link with edit permission
        |
        | WebDAV over HTTPS
        v
rclone mount service on the Ubuntu VM
        |
        | /srv/code-server/research-drive (FUSE mount)
        v
Docker Compose bind mount
        |
        v
/config/research-drive in code-server
```

The shared folder is mounted at `/config/research-drive` in the browser editor. The existing local code-server workspace remains `/config/workspace`. A dedicated non-login Linux account named `codeserver` owns the mount and runs code-server's file operations; it is not tied to an individual administrator's SSH account.

## Requirements

- Use the designated existing SURF Research Cloud **Collaboration Organisation (CO)**. Create a new workspace within that CO, then create its Ubuntu VM from the mandatory catalog item **`TINY-24.04-BBB-4.0`**. In the SRC portal, open **Development -> Catalog items**, search for `TINY`, and select **`TINY-24.04-BBB-4.0`**. It provides the required Ubuntu 24.04 and Docker-enabled starting environment for this deployment.
- `sudo` access on that Ubuntu VM.
- A SURF Research Drive shared link such as `https://hr.data.surf.nl/s/SHARE_TOKEN`.
- The link must grant **Upload and edit** (or equivalent) permission. A read-only link cannot be made writable by local configuration.
- The share password, if the link is password protected.
- Enough local disk space for rclone's VFS cache. The defaults below reserve the cache beneath `/srv/code-server/rclone-cache`.

Do not use the browser share URL as the WebDAV endpoint. For a public shared link, rclone uses the documented public WebDAV endpoint and the token after `/s/` as its username.

## 1. Create the SRC CO workspace and VM from the required catalog item

1. Open the [SURF Research Cloud portal](https://portal.live.surfresearchcloud.nl/) and select the designated existing Collaboration Organisation (CO).
2. Create a new workspace within that CO for the code-server and Research Drive integration.
3. Select **Development -> Catalog items**.
4. Search for `TINY`.
5. Select **`TINY-24.04-BBB-4.0`**, whose subtitle identifies BigBlueButton 4.0, Greenlight v3, and SURF Research Drive.
6. Create the Ubuntu VM in the CO workspace from this catalog item and add the required SSH keys, network rules, and persistent storage according to the project requirements.
7. Connect to the new VM and verify the operating system and Docker availability before installing code-server:

![alt text](VERSION_VERIFICATION.png)

```bash
cat /etc/os-release
sudo docker info >/dev/null
sudo docker compose version
```

Do not substitute one of the Docker Compose Langflow `TINY` catalog items. This guide requires **`TINY-24.04-BBB-4.0`** as its VM baseline.

## 2. Prepare the deployment directory

Run all commands in this section on the Ubuntu VM over SSH.

```bash
mkdir -p ~/VSCode
cd ~/VSCode
sudo install -d -o root -g root -m 0755 /srv/code-server
sudo install -d -o codeserver -g codeserver -m 0700 \
  /srv/code-server/research-drive /srv/code-server/rclone-cache
```

Install rclone and FUSE:

```bash
sudo apt-get update
sudo apt-get install -y rclone fuse3
rclone version
```

Create and verify the dedicated service account before creating its directories:

```bash
if ! id codeserver >/dev/null 2>&1; then
  sudo useradd --system --create-home --home-dir /var/lib/code-server \
    --shell /usr/sbin/nologin codeserver
fi
id codeserver
```

If `codeserver` did not exist, run the directory command again after this command. The expected account has a numeric UID and GID but no SSH login shell.

Confirm that FUSE permits a controlled non-root service mount with `--allow-other`:

```bash
grep -E '^user_allow_other$' /etc/fuse.conf || \
  echo 'user_allow_other is not enabled yet; the setup command below will enable it.'
```

## 3. Extend the root-owned private `.env`

The existing `~/VSCode/.env` is replaced by a root-owned deployment configuration. It contains the browser password and Research Drive credentials, so neither the `codeserver` account nor browser users can read it. Because `~/VSCode` is writable by the SSH administrator, `sudoedit` correctly refuses to edit files there. Create the root-owned file and edit it as root instead:

```bash
cd ~/VSCode
sudo install -o root -g root -m 600 /dev/null .env
sudo nano .env
```

Add these values, replacing the token and password. Keep `RD_PASSWORD` empty only when the share has no password.

```dotenv
# SURF Research Drive public shared link. Do not put credentials in this URL.
RD_SHARED_LINK='https://hr.data.surf.nl/s/REPLACE_WITH_SHARE_TOKEN'
RD_PASSWORD='REPLACE_WITH_THE_SHARE_PASSWORD'

# Dedicated service account and host-side rclone paths.
CODE_SERVER_USER='codeserver'
RD_MOUNT_DIR='/srv/code-server/research-drive'
RD_CACHE_DIR='/srv/code-server/rclone-cache'
```

Do not use `~` in `.env`: systemd does not expand it. Do not change `CODE_SERVER_USER` unless the service account and all ownership commands are changed consistently.

Restrict access to the file:

```bash
cd ~/VSCode
sudo stat -c '%U:%G %a %n' .env
```

For a public shared link in the form `https://hr.data.surf.nl/s/AbCd123`, rclone derives:

| rclone setting | Value |
|---|---|
| `type` | `webdav` |
| `url` | `https://hr.data.surf.nl/public.php/webdav/` |
| `vendor` | `other` |
| `user` | `AbCd123` |
| `pass` | The share password, obscured by `rclone obscure` |

The share URL and password remain only in the root-owned `.env`; they are not added to `docker-compose.yaml`, Git, browser-terminal environment variables, or shell history.

## 4. Create the rclone setup script

Create `~/VSCode/setup-research-drive.sh`:

Create an empty file with Nano:

```bash
cd ~/VSCode
nano setup-research-drive.sh
```

Paste **only** the script syntax in the next block into Nano. The first line in the file must be `#!/usr/bin/env bash`. Do not paste `cd ~/VSCode`, `cat > ...`, `SCRIPT`, `chmod`, or `bash -n` into the file.

```bash
#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ENV_FILE="$SCRIPT_DIR/.env"
CONFIG_DIR="/etc/rclone"
CONFIG_FILE="$CONFIG_DIR/research-drive.conf"
SERVICE_FILE="/etc/systemd/system/research-drive-rclone.service"

die() { printf 'Error: %s\n' "$*" >&2; exit 1; }

[ -f "$ENV_FILE" ] || die "Missing $ENV_FILE"
[ "$(stat -c '%U:%G' "$ENV_FILE")" = 'root:root' ] || die "$ENV_FILE must be owned by root:root"
[ "$(stat -c '%a' "$ENV_FILE")" = '600' ] || die "$ENV_FILE must have mode 600"

set -a
# shellcheck disable=SC1090
. "$ENV_FILE"
set +a

RD_SHARED_LINK="${RD_SHARED_LINK:-}"
RD_PASSWORD="${RD_PASSWORD:-}"
CODE_SERVER_USER="${CODE_SERVER_USER:-codeserver}"
RD_MOUNT_DIR="${RD_MOUNT_DIR:-}"
RD_CACHE_DIR="${RD_CACHE_DIR:-}"

[[ "$RD_SHARED_LINK" =~ ^https://hr\.data\.surf\.nl/s/([A-Za-z0-9_-]+)$ ]] || \
  die 'RD_SHARED_LINK must be https://hr.data.surf.nl/s/SHARE_TOKEN'
TOKEN="${BASH_REMATCH[1]}"
[ -n "$RD_MOUNT_DIR" ] && [ -n "$RD_CACHE_DIR" ] || \
  die 'RD_MOUNT_DIR and RD_CACHE_DIR are required in .env'
[ "$CODE_SERVER_USER" = 'codeserver' ] || die 'CODE_SERVER_USER must be codeserver'
id "$CODE_SERVER_USER" >/dev/null 2>&1 || die 'The codeserver account does not exist; create it first.'

case "$RD_MOUNT_DIR" in /srv/code-server/*) ;; *) die 'RD_MOUNT_DIR must be below /srv/code-server' ;; esac
case "$RD_CACHE_DIR" in /srv/code-server/*) ;; *) die 'RD_CACHE_DIR must be below /srv/code-server' ;; esac

sudo install -d -m 0755 /etc/fuse.conf.d
if ! sudo grep -qxF 'user_allow_other' /etc/fuse.conf; then
  printf '%s\n' 'user_allow_other' | sudo tee -a /etc/fuse.conf >/dev/null
fi

sudo install -d -o root -g "$CODE_SERVER_USER" -m 0750 "$CONFIG_DIR"
sudo install -d -o "$CODE_SERVER_USER" -g "$CODE_SERVER_USER" -m 0700 \
  "$RD_MOUNT_DIR" "$RD_CACHE_DIR"
if [ -n "$RD_PASSWORD" ]; then
  OBSCURED_PASSWORD="$(rclone obscure "$RD_PASSWORD")"
else
  OBSCURED_PASSWORD=""
fi
umask 077
sudo tee "$CONFIG_FILE" >/dev/null <<EOF
[research-drive]
type = webdav
url = https://hr.data.surf.nl/public.php/webdav/
vendor = other
user = $TOKEN
${OBSCURED_PASSWORD:+pass = $OBSCURED_PASSWORD}
EOF
sudo chown root:"$CODE_SERVER_USER" "$CONFIG_FILE"
sudo chmod 0640 "$CONFIG_FILE"

sudo -u "$CODE_SERVER_USER" rclone lsd 'research-drive:' --config "$CONFIG_FILE" >/dev/null

sudo tee "$SERVICE_FILE" >/dev/null <<EOF
[Unit]
Description=SURF Research Drive shared-link mount for code-server
Wants=network-online.target
After=network-online.target

[Service]
Type=simple
User=$CODE_SERVER_USER
Group=$CODE_SERVER_USER
ExecStartPre=/usr/bin/mkdir -p $RD_MOUNT_DIR $RD_CACHE_DIR
ExecStart=/usr/bin/rclone mount research-drive: $RD_MOUNT_DIR --config $CONFIG_FILE --cache-dir $RD_CACHE_DIR --vfs-cache-mode full --vfs-cache-max-age 24h --dir-cache-time 5m --poll-interval 0 --allow-other --umask 002 --log-level INFO
ExecStop=/bin/fusermount3 -uz $RD_MOUNT_DIR
Restart=on-failure
RestartSec=10

[Install]
WantedBy=multi-user.target
EOF

sudo systemctl daemon-reload
sudo systemctl enable --now research-drive-rclone.service
sudo systemctl is-active --quiet research-drive-rclone.service
for _ in $(seq 1 10); do
  mountpoint -q "$RD_MOUNT_DIR" && break
  sleep 1
done
mountpoint -q "$RD_MOUNT_DIR" || die "rclone service is active but $RD_MOUNT_DIR is not mounted; inspect its journal"
printf 'Research Drive is mounted at %s\n' "$RD_MOUNT_DIR"
```

Save the file with `Ctrl+O`, press `Enter`, then exit with `Ctrl+X`. Validate its syntax before running it:

```bash
cd ~/VSCode
chmod 700 setup-research-drive.sh
bash -n setup-research-drive.sh
```

The syntax check produces no output when the file is valid. Confirm the first and last lines before executing it:

```bash
head -n 1 setup-research-drive.sh
tail -n 1 setup-research-drive.sh
```

Expected output:

```text
#!/usr/bin/env bash
printf 'Research Drive is mounted at %s\n' "$RD_MOUNT_DIR"
```

Run it as an administrator with `sudo`; it creates root-owned configuration and a system service:

```bash
cd ~/VSCode
sudo ./setup-research-drive.sh
```

The script validates that the shared link can be listed before creating and starting the systemd service. It then waits up to 10 seconds for the FUSE mount to become visible. This avoids a timing race where systemd reports rclone as active shortly before `mountpoint` can observe the mount. If the listing fails, correct the link token, share password, or share permissions before continuing.

The script supports both password-protected and passwordless shared links. It runs `rclone obscure` only when `RD_PASSWORD` is non-empty; `rclone obscure` rejects an empty password argument.

> `rclone obscure` prevents accidental plaintext display in the rclone configuration; it is not encryption. Protect `.env`, `/etc/rclone/research-drive.conf`, VM snapshots, and host access.

## 5. Create the code-server Docker Compose deployment

This guide creates the complete Docker Compose deployment, including the Dockerfile, Caddyfile, and startup script. Do not use a partial `docker-compose.yaml` from another guide; create the files in this section as shown.

### 5.1 Add code-server settings to `.env`

The root-owned `.env` must also contain the code-server settings. Determine the dedicated account IDs, then edit `.env` as root:

```bash
id -u codeserver
id -g codeserver
cd ~/VSCode
sudo nano .env
```

Add or update these values. Replace `CODE_SERVER_PASSWORD` and `DOMAIN` with suitable values for the VM. `PUID` and `PGID` must be the numeric values returned by the preceding commands.

Generate a strong browser-login password before editing `.env`:

```bash
openssl rand -base64 32
```

Copy its output into `CODE_SERVER_PASSWORD`, retaining the surrounding single quotes because the generated password can contain special characters.

```dotenv
PUID=REPLACE_WITH_CODESERVER_UID
PGID=REPLACE_WITH_CODESERVER_GID
TZ='Europe/Amsterdam'
CODE_SERVER_PASSWORD='REPLACE_WITH_A_STRONG_BROWSER_PASSWORD'
DOMAIN='REPLACE_WITH_VM_FQDN'
```

### 5.2 Create the local directory and Dockerfile

```bash
cd ~/VSCode
mkdir -p config/workspace
cat > Dockerfile <<'EOF'
# Deliberately inherit the image's existing entrypoint and runtime behavior.
FROM lscr.io/linuxserver/code-server:latest
EOF
```

The Dockerfile creates the local image used by Compose. It deliberately inherits the code-server image unchanged; add development packages only when required.

Verify that the Dockerfile and persistent workspace directory were created:

```bash
cd ~/VSCode
ls -la Dockerfile config
cat Dockerfile
```
![alt text](verify-dockerfile-local-image.png)


### 5.3 Create `docker-compose.yaml`

The exact filename is `docker-compose.yaml`.

Run the entire following block in the Ubuntu terminal. It creates `~/VSCode/docker-compose.yaml`; do not paste these commands into the Dockerfile or `.env`.

```bash
cd ~/VSCode
cat > docker-compose.yaml <<'EOF'
name: visualstudio

services:
  code-server:
    build:
      context: .
      dockerfile: Dockerfile
    image: src-vscode:local
    restart: unless-stopped
    environment:
      PUID: "${PUID:?Set PUID in .env}"
      PGID: "${PGID:?Set PGID in .env}"
      TZ: "${TZ:-Europe/Amsterdam}"
      PASSWORD: "${CODE_SERVER_PASSWORD:?Set CODE_SERVER_PASSWORD in .env}"
      # Open the mounted Research Drive folder in code-server by default.
      # Do not use /research-drive: that path does not exist in the container.
      DEFAULT_WORKSPACE: /config/research-drive
    volumes:
      - ./config:/config
      - /srv/code-server/research-drive:/config/research-drive:rw
    networks:
      - editor
    logging:
      driver: json-file
      options:
        max-size: "10m"
        max-file: "3"

  caddy:
    image: caddy:2
    restart: unless-stopped
    depends_on:
      - code-server
    environment:
      DOMAIN: "${DOMAIN:?Set DOMAIN in .env}"
    ports:
      - "80:80"
      - "443:443"
    volumes:
      - ./Caddyfile:/etc/caddy/Caddyfile:ro
      - caddy_data:/data
      - caddy_config:/config
    networks:
      - editor
    logging:
      driver: json-file
      options:
        max-size: "10m"
        max-file: "3"

networks:
  editor:
    driver: bridge

volumes:
  caddy_data:
  caddy_config:
EOF
```

Verify that the file exists and review its contents before continuing:

```bash
cd ~/VSCode
ls -la docker-compose.yaml
sed -n '1,200p' docker-compose.yaml
```

Before starting the deployment, validate the rendered Compose configuration.
The command must print exactly `/config/research-drive`:

```bash
cd ~/VSCode
sudo docker compose config | awk '/DEFAULT_WORKSPACE:/ {print $2}'
```

Do not continue if it prints `/config/workspace`, `/research-drive`, or no
value. Set `DEFAULT_WORKSPACE: /config/research-drive` in
`docker-compose.yaml` and rerun the validation command.

The bind-mount source `/srv/code-server/research-drive` must exactly match `RD_MOUNT_DIR` in `.env`. Only Caddy publishes ports `80` and `443`; code-server port `8443` remains internal to the Compose network. Do not bind-mount the Docker socket, a whole host home directory, or the host root filesystem into code-server.

### 5.4 Create `Caddyfile`

```bash
cd ~/VSCode
cat > Caddyfile <<'EOF'
{$DOMAIN} {
    encode zstd gzip
    reverse_proxy code-server:8443
}
EOF
```

`DOMAIN` must be the VM's public FQDN and its DNS record must point to the VM. Allow inbound TCP ports `80` and `443` in the SRC security group before starting Caddy.

Verify that the file exists and contains the expected reverse-proxy rule:

```bash
cd ~/VSCode
ls -la Caddyfile
cat Caddyfile
```

![alt text](caddy.png)

The `{$DOMAIN}` placeholder receives the `DOMAIN` value from `.env` when Compose starts Caddy. Caddy accepts HTTPS requests for that name, obtains and renews its TLS certificate, then forwards the requests over the private Compose network to code-server on port `8443`. Code-server port `8443` is not published directly on the VM.

### 5.5 Create `start-vscode.sh`

Run the entire following block in the Ubuntu terminal. It creates the startup script at `~/VSCode/start-vscode.sh`; do not paste it into `Dockerfile`, `docker-compose.yaml`, `Caddyfile`, or `.env`.

```bash
cd ~/VSCode
cat > start-vscode.sh <<'SCRIPT'
#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")"
sudo docker compose config --quiet
sudo docker compose build --pull code-server
sudo docker compose pull caddy
sudo docker compose run --rm --no-deps caddy \
  caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile
sudo docker compose up -d
sudo docker compose ps
sudo docker compose logs --tail=80 code-server caddy
SCRIPT

bash -n start-vscode.sh
chmod 700 start-vscode.sh
```

Verify that the script exists and that its shell syntax is valid:

```bash
cd ~/VSCode
ls -la start-vscode.sh
bash -n start-vscode.sh
head -n 1 start-vscode.sh
tail -n 1 start-vscode.sh
```

![alt text](shell-syntax.png)

`bash -n` produces no output when the script is valid. The script first validates the Compose configuration and builds the local code-server image from `Dockerfile`. It then pulls and validates Caddy, starts both containers, and displays their current status and recent logs.

### 5.6 Start code-server

Check that no other service owns ports `80` or `443`, then start the complete deployment:

```bash
sudo ss -ltnp '( sport = :80 or sport = :443 )'
~/VSCode/start-vscode.sh
```

![alt text](server-deplyoment-01.png)
![alt text](server-deplyoment-02.png)
![alt text](server-deplyoment-03.png)


If another service is listening on either port, stop here and integrate code-server with that existing reverse proxy instead of starting a competing Caddy service.

## 6. Verify read/write access

Verify the host mount first:

```bash
cd ~/VSCode
sudo systemctl status research-drive-rclone.service --no-pager
mountpoint /srv/code-server/research-drive
sudo -u codeserver touch /srv/code-server/research-drive/.code-server-write-test
sudo -u codeserver rm /srv/code-server/research-drive/.code-server-write-test
```

The `DEFAULT_WORKSPACE` value must be `/config/research-drive`. This is the
container path for the host mount. It is not `/research-drive` and it is not
the local-only `/config/workspace` directory.

### Apply a workspace-path change

Docker Compose uses `docker-compose.yaml` only when it creates a container.
Editing `DEFAULT_WORKSPACE` does **not** modify the environment of an already
running `code-server` container. Therefore, after correcting the path, first
verify the file and then recreate the `code-server` container:

```bash
cd ~/VSCode
grep DEFAULT_WORKSPACE docker-compose.yaml
sudo docker compose up -d --force-recreate code-server
sudo docker compose exec code-server sh -lc 'pwd; ls -la /config/research-drive'
```

`grep` is a read-only check: it confirms that `docker-compose.yaml` contains
`DEFAULT_WORKSPACE: /config/research-drive`. The `--force-recreate` command
removes and replaces only the `code-server` container; it does not remove the
`config` directory, the Research Drive mount, or the Caddy container. The new
container receives the corrected environment variable when it starts.

Open the browser at the normal code-server URL after the container restarts.
The Explorer root should be `research-drive` and should contain the files on
SURF Research Drive. Do not click the folder label as though it were a file;
expand it using its arrow or refresh Explorer.

Then open code-server and use **Terminal -> New Terminal**:

```bash
id
ls -la /config/research-drive
touch /config/research-drive/.code-server-write-test
rm /config/research-drive/.code-server-write-test
```

If a terminal displays `Starting directory (cwd) '/research-drive/' does not
exist`, close that terminal. The deployment was started with an obsolete
workspace path. Apply the Compose correction above and recreate the
`code-server` container; do not attempt to create `/research-drive`.

Confirm in the SURF Research Drive web interface that the temporary file appears and is removed. This verifies the complete chain: code-server -> Docker bind mount -> rclone -> SURF Research Drive.

## Operations

### Check status and logs

```bash
sudo systemctl status research-drive-rclone.service --no-pager
sudo journalctl -u research-drive-rclone.service -n 100 --no-pager
```

### Restart after changing `.env`

```bash
cd ~/VSCode
sudo systemctl restart research-drive-rclone.service
mountpoint /srv/code-server/research-drive
sudo docker compose restart code-server
```

Restart code-server after the mount has returned. Do not edit `/etc/rclone/research-drive.conf` directly; change `.env` and rerun `sudo ./setup-research-drive.sh` instead.

### Stop or remove access

```bash
sudo systemctl disable --now research-drive-rclone.service
sudo rm /etc/systemd/system/research-drive-rclone.service
sudo systemctl daemon-reload
```

Then remove the `/config/research-drive` bind mount from `docker-compose.yaml` and recreate code-server:

```bash
cd ~/VSCode
sudo docker compose up -d --force-recreate code-server
```

Keep the project data and cache unless their removal is explicitly approved.

## Troubleshooting

### `rclone lsd` fails

- Confirm the browser URL is exactly `https://hr.data.surf.nl/s/TOKEN`.
- Confirm the shared link is still active and has edit/upload permission.
- Confirm the password is the share password, not an institutional password.
- Review the service log without sharing it publicly; filenames and paths can be sensitive.

```bash
sudo journalctl -u research-drive-rclone.service -n 100 --no-pager
```

### The service is active but the script says the directory is not mounted

FUSE mount visibility can lag slightly behind systemd declaring the rclone process active. The current script waits up to 10 seconds to avoid this. If it still reports an error, inspect the service and confirm the mount directly:

```bash
sudo systemctl status research-drive-rclone.service --no-pager
sudo journalctl -u research-drive-rclone.service -n 100 --no-pager
mountpoint /srv/code-server/research-drive
```

Proceed only when `mountpoint` reports that `/srv/code-server/research-drive` is a mountpoint.

### The mount is active but writes fail

The link is likely view-only, expired, quota-limited, locked, or governed by a Research Drive policy. Grant edit permission to a dedicated share or use a dedicated WebDAV/service account with write access.

### code-server cannot see `/config/research-drive`

Check that the host mount exists before Docker starts and that the Compose source path exactly matches `.env`:

```bash
cd ~/VSCode
mountpoint /srv/code-server/research-drive
sudo docker compose exec code-server ls -la /config/research-drive
```

### Explorer is empty although files are visible on SURF Research Drive

This indicates a code-server workspace configuration problem, not an rclone
upload problem, when the following command lists the expected files:

```bash
cd ~/VSCode
sudo docker compose exec code-server ls -la /config/research-drive
```

Check the active Compose configuration:

```bash
cd ~/VSCode
sudo docker compose config | grep -A1 DEFAULT_WORKSPACE
```

It must show `/config/research-drive`. If it shows `/config/workspace` or
`/research-drive`, edit `docker-compose.yaml` to use
`DEFAULT_WORKSPACE: /config/research-drive`. Because editing a Compose file
does not update a running container, verify the file and recreate code-server:

```bash
cd ~/VSCode
grep DEFAULT_WORKSPACE docker-compose.yaml
sudo docker compose up -d --force-recreate code-server
sudo docker compose exec code-server ls -la /config/research-drive
```

After the commands complete, close browser tabs that include
`?folder=research-drive/`, then open only the normal code-server URL. Reload
the browser page after the new container is running. Files created in
`/config/workspace` are stored on the VM and do not upload to Research Drive.

### Permission denied inside code-server

Check the mount and container user IDs, then preserve ownership rather than using world-writable permissions:

```bash
cd ~/VSCode
id codeserver
sudo grep -E '^(PUID|PGID|RD_MOUNT_DIR|CODE_SERVER_USER)=' .env
ls -ld /srv/code-server/research-drive
```

The rclone service runs as `codeserver`. `PUID` and `PGID` in `.env` must match `codeserver`, not an administrator's SSH account.

## Access model: administrators versus browser users

The dedicated `codeserver` account follows the BigBlueButton pattern: one service account owns the automated Research Drive process, while individual administrators retain their own SSH accounts.

- **VM administrators** use their own SSH account and `sudo` only to create or update the service, edit the root-owned `.env`, restart Docker, or inspect logs.
- **Browser users** never run `sudo`. They work in code-server, whose container file operations use the `codeserver` UID/GID and can therefore read and write `/config/research-drive`.
- **The `codeserver` account** cannot be used for SSH login because it has `/usr/sbin/nologin`. It exists solely for the systemd rclone mount and matching code-server file ownership.
- **Shared-link permissions** remain the final authority: all browser users with code-server access receive the write capability granted to that shared link.

## Security and data-integrity considerations

- A write-enabled mount is not a backup and does not provide transactional protection.
- `rclone mount` uses a local VFS cache; a completed write can remain cached briefly before upload. Avoid VM shutdown while active writes are in progress.
- Do not edit the same file simultaneously in code-server and in another client without a documented collaboration/versioning workflow.
- Keep `.env`, rclone configuration, backups, and shared-link tokens out of Git, screenshots, shell history, and public support tickets.
- Scope the shared link to the smallest appropriate folder and rotate or revoke it when access is no longer required.
- The service mounts the shared folder only after network availability. code-server should be used only after `research-drive-rclone.service` is active.

## References

- [Existing code-server deployment guide](README.md)
- [SURF Research Drive rclone guide in this workspace](RCLONE_README_V01.md)
- [SURF: Programmatic access to Research Drive](https://servicedesk.surf.nl/wiki/spaces/WIKI/pages/102827595/Programmatic+access+to+Research+Drive)
- [SURF: Rclone and Research Drive](https://servicedesk.surf.nl/wiki/spaces/WIKI/pages/117179081/RD+How+to+use+Rclone+with+Research+Drive)
- [rclone WebDAV backend](https://rclone.org/webdav/)
- [rclone mount](https://rclone.org/commands/rclone_mount/)
