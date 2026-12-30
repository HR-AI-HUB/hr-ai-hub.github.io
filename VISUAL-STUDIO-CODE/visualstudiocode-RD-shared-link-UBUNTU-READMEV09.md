# Browser code-server and VS Code Remote SSH on SURF Research Cloud: Ubuntu 24.04 with SURF Research Drive

**V09 - Both approaches can be installed and used at the same time on the same Ubuntu VM.**
Run the installers one at a time, in either order. Follow only the route you need, or complete both if the VM has enough memory and disk space.

| | Browser code-server | Windows VS Code + Remote SSH |
| --- | --- | --- |
| Connection | `https://YOUR_FQDN` via Caddy on TCP `80/443` | SSH on TCP `22` (or your configured SSH port) |
| Runtime | Docker, dedicated `codeserver` account, Open VSX | Ubuntu SSH account, VS Code Server, Microsoft Marketplace |
| Research Drive on Ubuntu | `/srv/code-server/research-drive` | `/srv/research-drive` |
| Folder to open in Explorer | `/config/research-drive` | `/srv/research-drive` |
| Mount service | `research-drive-rclone.service` | `src-remote-vscode-research-drive.service` |

The two mounts have separate credentials and caches. They can point to the **same share**, but avoid editing the same file in both sessions: saves upload asynchronously and listings may lag. Keep absolute interpreter paths out of shared `.vscode/settings.json`; the two environments use different paths.

## Contents

- [Before you start](#before-you-start)
- [Browser setup](#browser-setup)
- [Remote SSH setup](#remote-ssh-setup)
  - [Refresh Research Drive in Remote SSH](#refresh-research-drive-in-remote-ssh)
- [Verify both on one VM](#verify-both-on-one-vm)
- [Troubleshooting and updates](#troubleshooting-and-updates)
- [Appendix: Full Bash scripts](#appendix-full-bash-scripts)
  - [`prepare-vscode-docker.sh`](#prepare-vscode-dockersh)
  - [`deploy-vscode-research-drive.sh`](#deploy-vscode-research-drivesh)
  - [`setup-src-remote-vscode.sh`](#setup-src-remote-vscodesh)

## Before you start

- **VM:** Ubuntu 24.04 (x64 or Arm64) with systemd, FUSE, a working SSH login with `sudo`, and outbound access to SURF WebDAV and the package and extension sources. Allow inbound SSH from your client (TCP `22` by default). No Ubuntu desktop or WSL is needed.
- **Share:** Use the full `https://hr.data.surf.nl/s/...` shared-folder link and its **share password**, not your SURF account or browser login password. Use **Upload and edit** for browser setup and whenever you want to save changes. For a share without a password, press Enter at the prompt.
- **Browser only:** Allow at least 10 GB of free disk space for the stack, plus room for the projects and both caches if using both routes. Use the SRC hostname that already resolves to this VM. Confirm inbound TCP `80/443` at the SRC and VM firewalls and that no other service owns those ports. Do not expose port `8443`.
- **First SSH connection:** Get the expected host key fingerprint from your administrator or the trusted SRC console. For ED25519, run `sudo ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub` on that console. From **local Windows PowerShell**, run `ssh USER@VM_HOST` and accept the key only if it matches. If a saved key changes, stop and verify why. Use your verified host or SSH alias for all examples below.

Download the linked `.sh` files as raw text (not the web page), with **LF** line endings. Keep scripts and credentials off Research Drive. Do not commit `.env` or share it in screenshots or logs.

## Browser setup

1. Save [prepare-vscode-docker.sh](./prepare-vscode-docker.sh) and [deploy-vscode-research-drive.sh](./deploy-vscode-research-drive.sh) in the same Windows folder. From **local Windows PowerShell** in that folder, create the destination and copy both scripts:

   ```powershell
   $vm = 'USER@VM_HOST'
   ssh $vm 'mkdir -p -m 700 ~/VSCode'
   if ($LASTEXITCODE -eq 0) {
       scp .\prepare-vscode-docker.sh .\deploy-vscode-research-drive.sh "${vm}:VSCode/"
   }
   ```

2. In your **Ubuntu Bash session over SSH**, run both installers without `sudo`. They elevate only for system tasks. The first script checks Docker, Compose, and Buildx and installs Ubuntu packages where needed. The second accepts the Anaconda default-channel terms; proceed only if this is approved for your use.

   ```bash
   cd "$HOME/VSCode" &&
   bash -n prepare-vscode-docker.sh && bash -n deploy-vscode-research-drive.sh &&
   bash prepare-vscode-docker.sh && bash deploy-vscode-research-drive.sh
   ```

   On a fresh install, enter the public hostname (no `https://` or path), then the Research Drive share link and password when prompted. The installer generates a separate browser password. An existing V08 browser deployment can reuse its `~/VSCode/.env`, hostname, password, and `config` directory; close files and confirm pending uploads before upgrading.

3. Once the stack starts, retrieve the browser password in a **private Ubuntu terminal**, then open `https://YOUR_FQDN` and log in. Do not share the command output.

   ```bash
   sudo sed -n "s/^CODE_SERVER_PASSWORD='\([^']*\)'$/\1/p" "$HOME/VSCode/.env"
   ```

4. Open `/config/research-drive` if Explorer does not open it automatically. Select interpreter `/config/anaconda3/bin/python` and notebook kernel **Python (Anaconda base)**. The path and label are retained for compatibility; a fresh installation uses Miniconda. Micromamba is at `/config/micromamba/bin/micromamba`.

Browser extensions come from Open VSX. Use Remote SSH for Foundry Toolkit, Data Wrangler, or official GitHub Copilot; do not point code-server at the Microsoft Marketplace or use an unverified VSIX.

## Remote SSH setup

1. **Connect to the VM in VS Code.**
   - Open [Windows VS Code Desktop](https://code.visualstudio.com/download) and install [Remote - SSH](https://marketplace.visualstudio.com/items?itemName=ms-vscode-remote.remote-ssh).
   - Press **Ctrl+Shift+P**, select **Remote-SSH: Connect to Host...**, and enter your verified `USER@VM_HOST` (without `ssh`) or your SSH alias. Choose **Linux** if prompted.
   - Wait for the bottom-left status bar to show **SSH: your-host**.

2. **Copy the installer from Windows PowerShell.** Copy [setup-src-remote-vscode.sh](./setup-src-remote-vscode.sh) to your Ubuntu home directory. Replace the Windows path and `USER@VM_HOST` with your own:

   ```powershell
   scp "C:\path\to\setup-src-remote-vscode.sh" USER@VM_HOST:~/
   ```

   Example (use your own path and destination):

   ```powershell
   scp "E:\github\hr-ai-hub.github.io\VISUAL-STUDIO-CODE\setup-src-remote-vscode.sh" rvanderwil@145.38.205.161:~/
   ```

   Once the transfer succeeds, the script is at `~/setup-src-remote-vscode.sh` on Ubuntu.

3. **Open a fresh terminal in the SSH-connected VS Code window.**
   - Confirm **SSH: your-host** is still visible. If a terminal was restored from an earlier connection, open a new one instead of reusing it.
   - Choose **Terminal > New Terminal** and use Bash.
   - Do not use Windows PowerShell, a standalone `ssh` shell, or a local VS Code terminal. The installer needs the remote `code` CLI and its VS Code Server socket (`VSCODE_IPC_HOOK_CLI`) to install extensions on Ubuntu.

4. **Verify the connection and run the installer without `sudo`.**

   ```bash
   whoami
   hostname -s
   code --list-extensions &&
     bash -n "$HOME/setup-src-remote-vscode.sh" &&
     bash "$HOME/setup-src-remote-vscode.sh"
   ```

   - If `code --list-extensions` fails, the installer does not run. See [Troubleshooting and updates](#troubleshooting-and-updates).
   - Enter the share link and password if prompted. Look for `Research Drive mount OK: /srv/research-drive` and `VS Code extensions OK: 19 required extensions installed on the SSH host.`

5. **Open Research Drive and select the notebook kernel.**
   - In the SSH window, choose **File > Open Folder** and enter `/srv/research-drive`.
   - Select the full interpreter path printed by the installer (`~/miniconda3/bin/python`) and the **Python (Miniconda - Remote SSH)** notebook kernel.

6. **Use Conda in a new Bash terminal.**
   - The installer initializes Conda for Bash. Choose **Terminal > New Terminal** in the same Remote SSH window to pick up Conda and Micromamba. The terminal that ran the installer does not pick up the changes automatically.
   - Run:

     ```bash
     conda activate base && python --version
     ```

   - No manual `source` command is needed. The selected VS Code notebook kernel does not require terminal activation.

### Remote extensions

The installer verifies these IDs on the SSH host. The Windows **Remote - SSH** extension is separate.

| Purpose | Marketplace extension IDs |
| --- | --- |
| Python | `ms-python.python`, `ms-python.debugpy`, `ms-python.pylint`, `ms-python.vscode-pylance`, `ms-python.vscode-python-envs` |
| Notebooks | `ms-toolsai.jupyter`, `ms-toolsai.jupyter-keymap`, `ms-toolsai.jupyter-renderers`, `ms-toolsai.vscode-jupyter-cell-tags`, `ms-toolsai.vscode-jupyter-slideshow`, `jithurjacob.nbpreviewer` |
| Data | `ms-toolsai.datawrangler` |
| Azure | `ms-azuretools.vscode-azure-github-copilot`, `ms-azuretools.vscode-azure-mcp-server`, `ms-azuretools.vscode-azureresourcegroups` |
| Foundry | `ms-windows-ai-studio.windows-ai-studio` |
| Web and Markdown | `christian-kohler.npm-intellisense`, `ritwickdey.liveserver`, `bierner.markdown-preview-github-styles` |

Using Foundry Toolkit still requires sign-in, a Foundry project, and any runtime the toolkit requests on the SSH host. The Azure Copilot extension in the table is not a substitute for GitHub Copilot access or sign-in.

### Refresh Research Drive in Remote SSH

If a file added, renamed, or deleted elsewhere isn't reflected in `/srv/research-drive`:

1. In the **VS Code Remote SSH terminal**, run:

   ```bash
   sudo systemctl kill --kill-whom=main --signal=HUP src-remote-vscode-research-drive.service
   ```

2. Click **Refresh** in VS Code's **Explorer** to read the updated listing.

`HUP` tells rclone to clear its cached directory listings without restarting the mount or affecting browser code-server. Explorer refresh alone does not clear the rclone cache. This does not force pending uploads to finish; confirm those in the Research Drive web UI.

## Verify both on one VM

Keep the **browser tab and the SSH-connected VS Code window open at the same time**. In the VM's SSH terminal, check both services and host mounts:

```bash
systemctl is-active research-drive-rclone.service &&
systemctl is-active src-remote-vscode-research-drive.service &&
findmnt --mountpoint /srv/code-server/research-drive &&
findmnt --mountpoint /srv/research-drive
```

In the **browser code-server terminal**, confirm the bind mount is FUSE, list it, and check the container tools:

```bash
grep -E ' /config/research-drive .* - fuse[.]rclone ' /proc/self/mountinfo &&
ls -A /config/research-drive &&
/config/anaconda3/bin/python --version &&
/config/micromamba/bin/micromamba --version
```

Repeat the browser mount check after a VM reboot or a browser mount restart before editing files. In a **new Bash terminal in the Remote SSH window**, check the SSH user's workspace and tools:

```bash
conda activate base &&
cd /srv/research-drive && ls -A && python --version && micromamba --version &&
code --list-extensions
```

The SSH prompt may look like `(base) rvanderwil@vscubuntu:/srv/research-drive$`. Use `whoami` and `hostname -s` for your own account and host. For a one-route install, run only that route's checks. In each editor, run a notebook cell with the selected kernel. Listing verifies **read access**, not uploads. If writing is required, save a unique test file from each editor, confirm each upload in the Research Drive web UI, then remove the test files.

## Troubleshooting and updates

| Symptom or task | What to do |
| --- | --- |
| WebDAV rejects the share | Verify the full link, its share password, and the share permissions. From the same terminal and script location as setup, rerun the affected installer with `--update`. If using the same share on both routes, update each separately. |
| Remote SSH shows a stale Research Drive listing | Follow [Refresh Research Drive in Remote SSH](#refresh-research-drive-in-remote-ssh) to clear rclone's directory cache, then refresh Explorer. |
| Mount or I/O error | Check `sudo journalctl -u SERVICE -n 50 --no-pager`, replacing `SERVICE` with the relevant unit in the table above. Check the actual listing again; an active unit alone is not proof of access. Do not share unredacted logs. |
| Browser opened after a reboot or mount restart but Explorer is empty | Verify `/srv/code-server/research-drive` is mounted and `sudo -u codeserver ls -A /srv/code-server/research-drive` succeeds. Then run `cd "$HOME/VSCode" && sudo docker compose up -d --no-deps --force-recreate code-server` and repeat the browser FUSE check. Docker can bind the empty host directory if it starts before rclone. |
| Browser URL does not open | Check SRC DNS and inbound `80/443`. Run `cd "$HOME/VSCode" && sudo docker compose logs --tail=50 caddy` for HTTPS or port diagnostics. If another reverse proxy owns those ports, do not start a second one. |
| Installer rejects the terminal or `code --list-extensions` fails | Reconnect with **Remote-SSH: Connect to Host...**, confirm **SSH: your-host** in the status bar, and choose **Terminal > New Terminal** in that window. If it still fails, run `type -P code` (expect a path ending in `/bin/remote-cli/code`) and `test -S "${VSCODE_IPC_HOOK_CLI:-}" && echo 'VS Code socket OK'` before retrying. |
| `conda: command not found` | Open a fresh Bash terminal in the Remote SSH window. If `"$HOME/miniconda3/bin/conda" --version` works, rerun step 4 with the current installer to initialize Bash, then open another new terminal. If `~/miniconda3` exists but the executable is missing, repair the incomplete installation first. |
| Remote extensions or Micromamba are missing | Rerun the SSH installer in a fresh **VS Code Remote SSH integrated terminal** with saved credentials. Resolve any reported Marketplace policy or compatibility errors, then open a new Bash terminal. |
| Legacy service name conflict | Check `systemctl cat research-drive-rclone.service`. If it mounts `/srv/research-drive` instead of `/srv/code-server/research-drive`, it belongs to an older SSH setup. Have the VM administrator back up and retire that setup before installing both. Do not overwrite an active mount. |

Normal reruns reuse credentials; rerunning the browser installer rebuilds the browser stack. Before changing shares or restarting a mount, close files and confirm pending uploads. The browser uses root-owned `~/VSCode/.env` (mode `600`); Remote SSH stores its private settings in `~/.config/src-remote-vscode`. rclone password obscuring is **not encryption**. To change the browser login rather than the share password, follow [the V08 password rotation steps](./visualstudiocode-RD-shared-link-UBUNTU-READMEV08.md#replace-the-password-in-an-existing-env).

[connect-research-drive.sh](./connect-research-drive.sh) is **optional troubleshooting only**. It checks whether the link and password can list the share; it writes separate private settings, does not mount Research Drive, and is not required by either installer.

## Appendix: Full Bash scripts

These are verbatim copies of the three setup scripts. If copying a script instead of downloading it, save only the contents of its Bash block under the filename shown, with LF line endings.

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

### `deploy-vscode-research-drive.sh`

```bash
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
conda="$conda_dir/bin/conda"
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
[[ -x $conda && -x $python ]] ||
  die "The Miniconda installation at $conda_dir is incomplete. Repair it before rerunning."
"$conda" --version
bashrc="$HOME/.bashrc"
if [[ -e $bashrc || -L $bashrc ]]; then
  [[ -f $bashrc && -r $bashrc && -w $bashrc ]] ||
    die "Cannot initialize Conda: $bashrc must be a readable, writable regular file."
fi
"$conda" init --user bash || die 'Conda could not initialize Bash. Check the output above.'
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
printf 'Open a new VS Code Remote SSH Bash terminal and run conda activate base.\n'
```
