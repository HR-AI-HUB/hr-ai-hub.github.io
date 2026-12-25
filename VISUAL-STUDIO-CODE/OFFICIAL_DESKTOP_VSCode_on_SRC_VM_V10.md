# Official desktop Visual Studio Code on an SRC VM with SURF Research Drive

Version: V10 — 20 December 2026.

## Effective request

Create a standalone, step-by-step deployment guide for using **official desktop
Visual Studio Code** as the user interface while developing on an Ubuntu 24.04
SURF Research Cloud (SRC) VM through **Remote - SSH**. The guide must provide
one idempotent shell script that configures the VM for Remote - SSH and mounts a
writable SURF Research Drive public shared link. The shared folder must be
available as the remote VS Code workspace. It must not use browser code-server.

## What this README provides

This guide configures:

- SSH on the SRC VM for Remote - SSH;
- a protected `rclone` system service that mounts one writable SURF Research
  Drive shared link;
- access to the mounted workspace for the administrator who connects through
  Remote - SSH;
- a remote workspace path at `/srv/research-drive`.

The desktop computer runs only the official Visual Studio Code interface. VS
Code extensions classified as remote execute their server-side components on
the VM. This is the correct architecture for using Marketplace extensions such
as Foundry Toolkit in a Remote - SSH window.

The VM domain name is an SSH destination, not a browser VS Code URL. Remote -
SSH authenticates the VM user over TCP port `22` with an approved SSH key or
VM-account password. There is no `https://DOMAIN` login page, Caddy proxy, or
code-server password in this deployment.

```text
Official desktop VS Code
        |
        | Remote - SSH
        v
Ubuntu 24.04 SRC VM
        |
        +-- VS Code Server and remote extensions
        |
        +-- /srv/research-drive
              |
              +-- rclone WebDAV/FUSE mount
                    |
                    +-- SURF Research Drive editable shared link
```

## 1. Prerequisites

- An SRC VM created from **`TINY-24.04-BBB-4.0`** or another approved Ubuntu
  24.04 image.
- An SSH administrator account on the VM with `sudo` rights.
- A reachable VM hostname or IP address, and inbound TCP port `22` permitted
  by the SRC/network firewall.
- A SURF Research Drive shared link with **Upload and edit** permission.
- The official [Visual Studio Code](https://code.visualstudio.com/) desktop
  client installed on the workstation.
- The Microsoft **Remote - SSH** extension installed in desktop VS Code.

> Anyone who can write to the selected Research Drive share can change workspace
> files. Use a dedicated share with the smallest suitable scope.

## 2. Protected `.env` secrets file

The VM setup script creates a root-owned `.env`-style secrets file at:

```text
/etc/src-remote-vscode/research-drive.env
```

It stores the SURF Research Drive shared-link URL and password. It is not stored
in the shared workspace, the administrator home folder, Git, or VS Code. The
script creates it with permissions `root:root 600`.

Its structure is:

```dotenv
# SURF Research Drive editable public shared link.
RD_SHARED_LINK='https://hr.data.surf.nl/s/REDACTED_SHARE_TOKEN'

# Leave empty only if the shared link has no password.
RD_PASSWORD='REDACTED_OR_EMPTY'
```

`REDACTED` values are examples only. Never commit, screenshot, or paste actual
secret values into a notebook, source file, ticket, or chat. The script prompts
for these values on its first run, so manually creating this file is unnecessary.

Verify only its ownership and permissions:

```bash
sudo stat -c '%U:%G %a %n' /etc/src-remote-vscode/research-drive.env
```

Expected output:

```text
root:root 600 /etc/src-remote-vscode/research-drive.env
```

Do not display the file contents in a shared terminal. To replace the link or
password, use the documented procedure in section 7.

## 3. Run one VM setup script

Log in to the SRC VM as the administrator and create a private configuration
directory:

```bash
mkdir -p ~/src-remote-vscode
chmod 700 ~/src-remote-vscode
cd ~/src-remote-vscode
nano setup-src-remote-vscode.sh
```

Paste **only** the following script into the file, save it, then exit Nano.
The script prompts for the Research Drive shared link and optional password. It
does not print either value. It generates a root-owned configuration file under
`/etc/src-remote-vscode/`, installs the required host packages, enables SSH,
and creates the mount service.

```bash
#!/usr/bin/env bash
set -Eeuo pipefail

CONFIG_DIR='/etc/src-remote-vscode'
ENV_FILE="$CONFIG_DIR/research-drive.env"
RCLONE_CONFIG="$CONFIG_DIR/research-drive.conf"
SERVICE_FILE='/etc/systemd/system/research-drive-rclone.service'
MOUNT_DIR='/srv/research-drive'
CACHE_DIR='/srv/research-drive-cache'

die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
prompt_required() {
  local value
  read -r -p "$1: " value
  [ -n "$value" ] || die "$1 is required"
  printf '%s' "$value"
}

[ "$(id -u)" -ne 0 ] || die 'Run this script as the SSH administrator, not as root.'
sudo -v

if [ -f "$ENV_FILE" ]; then
  printf 'Reuse the existing protected Research Drive configuration? [y/N] '
  read -r reuse
else
  reuse='n'
fi

if [[ "$reuse" =~ ^[Yy]$ ]]; then
  [ "$(sudo stat -c '%U:%G' "$ENV_FILE")" = 'root:root' ] || die "$ENV_FILE must be root-owned"
  [ "$(sudo stat -c '%a' "$ENV_FILE")" = '600' ] || die "$ENV_FILE must have mode 600"
else
  RD_SHARED_LINK="$(prompt_required 'SURF Research Drive shared link URL')"
  [[ "$RD_SHARED_LINK" =~ ^https://hr\.data\.surf\.nl/s/[A-Za-z0-9_-]+$ ]] || \
    die 'The shared link must have the form https://hr.data.surf.nl/s/SHARE_TOKEN'
  read -r -s -p 'SURF Research Drive password (leave empty when none): ' RD_PASSWORD
  printf '\n'

  sudo install -d -o root -g root -m 0700 "$CONFIG_DIR"
  sudo install -o root -g root -m 0600 /dev/null "$ENV_FILE"
  sudo tee "$ENV_FILE" >/dev/null <<EOF
RD_SHARED_LINK='$RD_SHARED_LINK'
RD_PASSWORD='$RD_PASSWORD'
EOF
fi

eval "$(sudo cat "$ENV_FILE")"
[[ "$RD_SHARED_LINK" =~ ^https://hr\.data\.surf\.nl/s/([A-Za-z0-9_-]+)$ ]] || die 'Invalid saved shared link'
TOKEN="${BASH_REMATCH[1]}"

sudo apt-get update
sudo apt-get install -y ca-certificates fuse3 openssh-server rclone
sudo systemctl enable --now ssh

sudo install -d -o root -g root -m 0755 /srv
sudo install -d -o "$USER" -g "$USER" -m 0700 "$MOUNT_DIR" "$CACHE_DIR"
sudo grep -qxF 'user_allow_other' /etc/fuse.conf || \
  printf '%s\n' 'user_allow_other' | sudo tee -a /etc/fuse.conf >/dev/null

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
sudo chown root:"$USER" "$RCLONE_CONFIG"
sudo chmod 0640 "$RCLONE_CONFIG"

sudo tee "$SERVICE_FILE" >/dev/null <<EOF
[Unit]
Description=SURF Research Drive shared-link mount for Remote - SSH
Wants=network-online.target
After=network-online.target

[Service]
Type=simple
User=$USER
Group=$USER
ExecStart=/usr/bin/rclone mount research-drive: $MOUNT_DIR --config $RCLONE_CONFIG --allow-other --vfs-cache-mode full --cache-dir $CACHE_DIR --dir-cache-time 1m --poll-interval 0 --umask 002
ExecStop=/bin/fusermount3 -uz $MOUNT_DIR
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF

sudo systemctl daemon-reload
sudo systemctl enable --now research-drive-rclone.service
for _ in {1..15}; do
  mountpoint -q "$MOUNT_DIR" && break
  sleep 1
done
mountpoint -q "$MOUNT_DIR" || die "Research Drive did not mount; inspect: sudo journalctl -u research-drive-rclone.service -n 100 --no-pager"

printf '\nSetup complete. Remote workspace: %s\n' "$MOUNT_DIR"
printf 'SSH status: '
sudo systemctl is-active ssh
```

Validate and run the script:

```bash
cd ~/src-remote-vscode
chmod 700 setup-src-remote-vscode.sh
bash -n setup-src-remote-vscode.sh
./setup-src-remote-vscode.sh
```

Run it again later and answer `y` to reuse the protected configuration. It will
reinstall missing packages, restore the service definition, and re-enable the
mount without asking for the share credentials.

## 4. Verify the VM

Run these commands on the VM:

```bash
sudo systemctl status ssh --no-pager
sudo systemctl status research-drive-rclone.service --no-pager
mountpoint /srv/research-drive
touch /srv/research-drive/.remote-vscode-write-test
rm /srv/research-drive/.remote-vscode-write-test
ls -la /srv/research-drive
```

All commands must complete successfully. Do not leave the test file in the
shared folder.

If UFW is enabled, allow SSH:

```bash
sudo ufw allow OpenSSH
sudo ufw status verbose
```

## 5. Connect from official desktop VS Code

### Find and install Remote - SSH in desktop VS Code

1. Open the **desktop** Visual Studio Code application.
2. Open **Extensions** with `Ctrl+Shift+X`.
3. Search for **Remote - SSH**.
4. Select the extension published by **Microsoft** and select **Install**.
5. Press `F1` or `Ctrl+Shift+P` to open the Command Palette.
6. Run **Remote-SSH: Add New SSH Host**.

Remote - SSH is a desktop VS Code extension. It does not appear in a browser
and is not installed on the VM manually. Once installed, VS Code uses it to
authenticate to the VM and install its matching VS Code Server automatically.

### Add and connect to the SRC VM

1. Open **Visual Studio Code** on the workstation.
2. Press `F1`, run **Remote-SSH: Add New SSH Host**, and enter:

   ```text
   ssh YOUR_VM_USER@YOUR_VM_HOSTNAME
   ```

3. Select the SSH configuration file offered by VS Code.
4. Press `F1`, run **Remote-SSH: Connect to Host**, then select that host.
5. Accept the host fingerprint only after checking it through the approved SRC
   administration channel.
6. Authenticate with the approved SSH key or account method.
7. In the remote VS Code window, select **File > Open Folder** and open:

   ```text
   /srv/research-drive
   ```

8. When prompted, trust the workspace only if the shared folder and its
   contents are trusted.

The lower-left status bar must show an SSH remote connection. Any terminal
opened in this window runs on the SRC VM, not on the workstation.

### What happens after connection

```text
Desktop VS Code
   |
   | SSH authentication, port 22
   v
SRC VM at YOUR_VM_HOSTNAME
   |
   +-- VS Code Server in ~/.vscode-server/
   +-- remote extensions, terminal, debugger, language services
   +-- /srv/research-drive
         |
         +-- rclone WebDAV/FUSE mount
               |
               +-- SURF Research Drive editable shared link
```

After successful SSH authentication, the desktop client installs a version-
matched **VS Code Server** under the remote user's `~/.vscode-server/`
directory. It communicates through encrypted SSH tunnels. Editor actions, file
operations, terminals, debugging, and remote extension messages travel inside
this authenticated connection; the VS Code Server is not publicly exposed as a
web application.

When `/srv/research-drive` is opened, the Explorer reads and writes files on
the VM. The VM's `rclone` service stages writes in its VFS cache and uploads
them to the SURF Research Drive shared link. Do not power off the VM while
writes are still being flushed.

## 6. Install Foundry Toolkit on the VM through the remote window

After connecting through Remote - SSH, open the Extensions view in the **remote
VS Code window** and install **Foundry Toolkit for VS Code** from the official
Microsoft Visual Studio Marketplace. Choose the remote installation target if
VS Code asks where to install it.

The extension user interface remains in desktop VS Code, while remote extension
components and project files are placed on the SRC VM. Select the existing
Foundry project and use its deployed models through Foundry Toolkit.

Foundry deployments do not become entries in the GitHub Copilot Chat model
picker. GitHub Copilot and Foundry Toolkit are separate model-selection systems.

## 7. Operations and troubleshooting

### Research Drive is not mounted

```bash
sudo systemctl status research-drive-rclone.service --no-pager
sudo journalctl -u research-drive-rclone.service -n 100 --no-pager
```

Confirm that the shared link still exists and has **Upload and edit** permission.
Do not paste the shared-link token, password, or `/etc/src-remote-vscode/`
configuration contents into tickets, screenshots, or chat.

### The remote window cannot connect

On the VM:

```bash
sudo systemctl status ssh --no-pager
sudo ss -tlnp | grep ':22'
```

Confirm that the SRC firewall/security rules permit TCP port `22` from the
workstation network. In desktop VS Code, use **Remote-SSH: Show Log** and act
on the specific reported error.

### Change the shared link or password

Do not edit the protected files manually. Remove only the configuration file,
then rerun the script and answer the prompts:

```bash
sudo rm /etc/src-remote-vscode/research-drive.env
cd ~/src-remote-vscode
./setup-src-remote-vscode.sh
```

The script regenerates the rclone configuration and restarts the mount service.

### Important limitations

- This setup is for official desktop VS Code through Remote - SSH, not browser
  code-server.
- A writable Research Drive share is not a backup or version-control system.
- Do not store credentials, API keys, SSH private keys, or `.env` files in the
  shared workspace.
- Shut down the VM only after writes to the mounted share have finished; rclone
  may still be flushing its local VFS cache.

## 8. Final checklist

- [ ] VM runs Ubuntu 24.04 and is reachable through SSH.
- [ ] `research-drive-rclone.service` is active.
- [ ] `/srv/research-drive` is mounted and writable.
- [ ] Desktop VS Code shows `SSH: YOUR_VM_HOSTNAME` in its status bar.
- [ ] `/srv/research-drive` is opened as the remote workspace.
- [ ] Foundry Toolkit is installed in the remote VS Code window when required.
