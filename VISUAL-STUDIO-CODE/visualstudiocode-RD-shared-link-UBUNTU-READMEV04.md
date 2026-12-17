# Dockerized code-server with a writable SURF Research Drive shared link

Version: V04 - 16 December 2026.

This guide extends the standalone Dockerized code-server deployment in [README.md](README.md). It mounts one **write-enabled** SURF Research Drive public shared link on the Ubuntu host with `rclone`, then exposes that mount read/write in code-server.

> Use a dedicated shared link or a dedicated service account with only the required project-folder permissions. A user who can log in to code-server can modify or delete files in the mounted shared folder.

## Architecture

```text
SURF Research Drive shared link with edit permission
        |
        | WebDAV over HTTPS
        v
rclone mount service on the Ubuntu VM
        |
        | ~/VSCode/research-drive (FUSE mount)
        v
Docker Compose bind mount
        |
        v
/config/research-drive in code-server
```

The shared folder is mounted at `/config/research-drive` in the browser editor. The existing local code-server workspace remains `/config/workspace`.

## Requirements

- Use the designated existing SURF Research Cloud **Collaboration Organisation (CO)**. Create a new workspace within that CO, then create its Ubuntu VM from the mandatory catalog item **`TINY-24.04-BBB-4.0`**. In the SRC portal, open **Development -> Catalog items**, search for `TINY`, and select **`TINY-24.04-BBB-4.0`**. It provides the required Ubuntu 24.04 and Docker-enabled starting environment for this deployment.
- The working standalone deployment from [README.md](README.md), located at `~/VSCode`.
- `sudo` access on that Ubuntu VM.
- A SURF Research Drive shared link such as `https://hr.data.surf.nl/s/SHARE_TOKEN`.
- The link must grant **Upload and edit** (or equivalent) permission. A read-only link cannot be made writable by local configuration.
- The share password, if the link is password protected.
- Enough local disk space for rclone's VFS cache. The defaults below reserve the cache beneath `~/VSCode/rclone-cache`.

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
cd ~/VSCode
mkdir -p research-drive rclone-cache
chmod 700 research-drive rclone-cache
```

Install rclone and FUSE:

```bash
sudo apt-get update
sudo apt-get install -y rclone fuse3
rclone version
```

Confirm that the SSH user can use FUSE:

```bash
grep -E '^user_allow_other$' /etc/fuse.conf || \
  echo 'user_allow_other is not enabled yet; the setup command below will enable it.'
```

## 3. Extend the private `.env`

The existing `~/VSCode/.env` already contains the code-server password and deployment values. Add the Research Drive settings below without removing existing lines.

```bash
cd ~/VSCode
nano .env
```

Add these values, replacing the token and password. Keep `RD_PASSWORD` empty only when the share has no password.

```dotenv
# SURF Research Drive public shared link. Do not put credentials in this URL.
RD_SHARED_LINK='https://hr.data.surf.nl/s/REPLACE_WITH_SHARE_TOKEN'
RD_PASSWORD='REPLACE_WITH_THE_SHARE_PASSWORD'

# rclone mount behaviour and the host-side cache location.
RD_MOUNT_DIR='/home/REPLACE_WITH_YOUR_LINUX_USER/VSCode/research-drive'
RD_CACHE_DIR='/home/REPLACE_WITH_YOUR_LINUX_USER/VSCode/rclone-cache'
```

Replace both occurrences of `REPLACE_WITH_YOUR_LINUX_USER` with the output of `whoami`. Do not use `~` in `.env`: systemd does not expand it.

Restrict access to the file:

```bash
cd ~/VSCode
chmod 600 .env
```

For a public shared link in the form `https://hr.data.surf.nl/s/AbCd123`, rclone derives:

| rclone setting | Value |
|---|---|
| `type` | `webdav` |
| `url` | `https://hr.data.surf.nl/public.php/webdav/` |
| `vendor` | `other` |
| `user` | `AbCd123` |
| `pass` | The share password, obscured by `rclone obscure` |

The share URL and password remain only in `.env`; they are not added to `docker-compose.yaml`, Git, or shell history.

## 4. Create the rclone setup script

Create `~/VSCode/setup-research-drive.sh`:

```bash
cd ~/VSCode
cat > setup-research-drive.sh <<'SCRIPT'
#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ENV_FILE="$SCRIPT_DIR/.env"
CONFIG_DIR="$HOME/.config/rclone"
CONFIG_FILE="$CONFIG_DIR/research-drive.conf"
SERVICE_FILE="/etc/systemd/system/research-drive-rclone.service"

die() { printf 'Error: %s\n' "$*" >&2; exit 1; }

[ -f "$ENV_FILE" ] || die "Missing $ENV_FILE"
[ "$(stat -c '%a' "$ENV_FILE")" = '600' ] || die "$ENV_FILE must have mode 600"

set -a
# shellcheck disable=SC1090
. "$ENV_FILE"
set +a

RD_SHARED_LINK="${RD_SHARED_LINK:-}"
RD_PASSWORD="${RD_PASSWORD:-}"
RD_MOUNT_DIR="${RD_MOUNT_DIR:-}"
RD_CACHE_DIR="${RD_CACHE_DIR:-}"

[[ "$RD_SHARED_LINK" =~ ^https://hr\.data\.surf\.nl/s/([A-Za-z0-9_-]+)$ ]] || \
  die 'RD_SHARED_LINK must be https://hr.data.surf.nl/s/SHARE_TOKEN'
TOKEN="${BASH_REMATCH[1]}"
[ -n "$RD_MOUNT_DIR" ] && [ -n "$RD_CACHE_DIR" ] || \
  die 'RD_MOUNT_DIR and RD_CACHE_DIR are required in .env'

case "$RD_MOUNT_DIR" in "$HOME/VSCode/"*) ;; *) die 'RD_MOUNT_DIR must be below ~/VSCode' ;; esac
case "$RD_CACHE_DIR" in "$HOME/VSCode/"*) ;; *) die 'RD_CACHE_DIR must be below ~/VSCode' ;; esac

sudo install -d -m 0755 /etc/fuse.conf.d
if ! sudo grep -qxF 'user_allow_other' /etc/fuse.conf; then
  printf '%s\n' 'user_allow_other' | sudo tee -a /etc/fuse.conf >/dev/null
fi

install -d -m 0700 "$CONFIG_DIR" "$RD_MOUNT_DIR" "$RD_CACHE_DIR"
OBSCURED_PASSWORD="$(printf '%s' "$RD_PASSWORD" | rclone obscure)"
umask 077
cat > "$CONFIG_FILE" <<EOF
[research-drive]
type = webdav
url = https://hr.data.surf.nl/public.php/webdav/
vendor = other
user = $TOKEN
pass = $OBSCURED_PASSWORD
EOF
chmod 600 "$CONFIG_FILE"

rclone lsd 'research-drive:' --config "$CONFIG_FILE" >/dev/null

sudo tee "$SERVICE_FILE" >/dev/null <<EOF
[Unit]
Description=SURF Research Drive shared-link mount for code-server
Wants=network-online.target
After=network-online.target

[Service]
Type=simple
User=$USER
Group=$(id -gn)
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
mountpoint -q "$RD_MOUNT_DIR" || die "rclone service started but $RD_MOUNT_DIR is not mounted"
printf 'Research Drive is mounted at %s\n' "$RD_MOUNT_DIR"
SCRIPT

chmod 700 setup-research-drive.sh
bash -n setup-research-drive.sh
```

Run it as the normal SSH user:

```bash
cd ~/VSCode
./setup-research-drive.sh
```

The script validates that the shared link can be listed before creating and starting the systemd service. If the listing fails, correct the link token, share password, or share permissions before continuing.

> `rclone obscure` prevents accidental plaintext display in the rclone configuration; it is not encryption. Protect `.env`, `~/.config/rclone/research-drive.conf`, VM snapshots, and host access.

## 5. Bind the mount into code-server

Edit the existing `docker-compose.yaml`:

```bash
cd ~/VSCode
nano docker-compose.yaml
```

Under the existing `code-server` service's `volumes:` list, add this line. The left side must exactly match `RD_MOUNT_DIR` in `.env`.

```yaml
      - /home/REPLACE_WITH_YOUR_LINUX_USER/VSCode/research-drive:/config/research-drive:rw
```

The resulting service section must retain its existing `./config:/config` mount and include both mounts:

```yaml
    volumes:
      - ./config:/config
      - /home/REPLACE_WITH_YOUR_LINUX_USER/VSCode/research-drive:/config/research-drive:rw
```

Validate and recreate only code-server:

```bash
cd ~/VSCode
sudo docker compose config --quiet
sudo docker compose up -d --force-recreate code-server
sudo docker compose ps
```

Do not bind-mount the whole host home directory or the Docker socket into code-server.

## 6. Verify read/write access

Verify the host mount first:

```bash
cd ~/VSCode
systemctl status research-drive-rclone.service --no-pager
mountpoint research-drive
touch research-drive/.code-server-write-test
rm research-drive/.code-server-write-test
```

Then open code-server and use **Terminal -> New Terminal**:

```bash
id
ls -la /config/research-drive
touch /config/research-drive/.code-server-write-test
rm /config/research-drive/.code-server-write-test
```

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
mountpoint research-drive
sudo docker compose restart code-server
```

Restart code-server after the mount has returned. Do not edit `~/.config/rclone/research-drive.conf` directly; change `.env` and rerun `./setup-research-drive.sh` instead.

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

### The mount is active but writes fail

The link is likely view-only, expired, quota-limited, locked, or governed by a Research Drive policy. Grant edit permission to a dedicated share or use a dedicated WebDAV/service account with write access.

### code-server cannot see `/config/research-drive`

Check that the host mount exists before Docker starts and that the Compose source path exactly matches `.env`:

```bash
cd ~/VSCode
mountpoint research-drive
sudo docker compose exec code-server ls -la /config/research-drive
```

### Permission denied inside code-server

Check the mount and container user IDs, then preserve ownership rather than using world-writable permissions:

```bash
cd ~/VSCode
id
grep -E '^(PUID|PGID|RD_MOUNT_DIR)=' .env
ls -ld research-drive
```

The setup script runs the rclone mount as the SSH user. `PUID` and `PGID` in `.env` should therefore match that user.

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
