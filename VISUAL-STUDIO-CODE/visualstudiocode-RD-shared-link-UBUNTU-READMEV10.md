# Browser code-server and VS Code Remote SSH with Dev Containers on SURF Research Cloud: Ubuntu 24.04 with SURF Research Drive

**V10: Both routes can run at the same time on one Ubuntu VM.** Use either route or both. Windows VS Code still connects over SSH. Only the Remote SSH **development environment** (Python, Conda packages managed by Micromamba, and Jupyter) moves into a Dev Container on Ubuntu. No Docker, WSL, or Ubuntu desktop is needed on Windows.

| | A. Browser code-server | B. Windows VS Code + Remote SSH + Dev Containers |
| --- | --- | --- |
| Connection | HTTPS via Caddy (`80/443`); `8443` stays internal | Existing SSH (`22` by default); no extra public port |
| Runtime on Ubuntu | Existing system Docker daemon and `codeserver` account | Separate rootless Docker daemon and non-root `mambauser` |
| Research Drive in the editor | `/config/research-drive`, read/write if the share permits it | `/mnt/research-drive`, one project share, read-only |
| Where to save notebooks and output | Research Drive or the browser's existing `/config` workspace | `/workspace/work`, a persistent Docker volume on VM disk |
| Extensions | Open VSX | Microsoft Marketplace, subject to policy and compatibility |

- [Before you start](#before-you-start)
- [A. Browser code-server](#a-browser-code-server)
- [B. Remote SSH with Dev Containers](#b-remote-ssh-with-dev-containers)
- [Verify both on one VM](#verify-both-on-one-vm)
- [LLM and data safety](#llm-and-data-safety)
- [Troubleshooting and updates](#troubleshooting-and-updates)
- [Appendix: Full Bash scripts](#appendix-full-bash-scripts)

## Before you start

- Use an [SRC](https://servicedesk.surf.nl/wiki/spaces/WIKI/pages/9798172/SURF+Research+Cloud) Ubuntu 24.04 VM with systemd, FUSE, and an SSH administrator. Check VM disk and RAM before running both, including capacity for the Dev Container image, volume, and browser cache. x64 offers the widest Marketplace extension compatibility.
- Verify the SSH host key on the trusted SRC console before accepting it. For ED25519, run `sudo ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub` on the console and compare the fingerprint when connecting from Windows. If a previously saved key changes, stop and verify why.
- Use the full `https://hr.data.surf.nl/s/...` link and the **share password**, not your SURF account password. For route B, create a **separate view-only share of one project folder**. For route A, enable **Upload and edit** only if saving back to Research Drive is required. Keep scripts, share credentials, and live environments on VM disk, not on WebDAV. Download scripts as raw text with LF line endings.

## A. Browser code-server

If it already works, **skip installation** and keep the browser daemon, configuration, and mount as they are. For a new setup, verify your VM hostname resolves and allow TCP `80/443` at the SRC and VM firewalls. Do not open `8443`.

| Step | Where | Action |
| --- | --- | --- |
| 1. Copy scripts | Windows PowerShell | Save [prepare-vscode-docker.sh](./prepare-vscode-docker.sh) and [deploy-vscode-research-drive.sh](./deploy-vscode-research-drive.sh) in the same folder. Use the commands below. |
| 2. Install | Ubuntu SSH | Run the installer pair below. They elevate only for VM tasks. Proceed only if the Anaconda default-channel terms are approved for your use. On a fresh setup, enter your hostname, share link, and share password. |
| 3. Sign in | Browser | Open `https://YOUR_FQDN` and sign in with the generated browser password, not the share password. |
| 4. Open a notebook | Browser code-server | Open `/config/research-drive`. Pick `/config/anaconda3/bin/python` and **Python (Anaconda base)** (retained names for the Miniconda installation). Micromamba is at `/config/micromamba/bin/micromamba`. |

From **Windows PowerShell** in the download folder (replace `USER@VM_HOST`):

```powershell
$vm = 'USER@VM_HOST'
ssh $vm 'mkdir -p -m 700 ~/VSCode'
if ($LASTEXITCODE -eq 0) {
    scp .\prepare-vscode-docker.sh .\deploy-vscode-research-drive.sh "${vm}:VSCode/"
}
```

In **Ubuntu Bash** over SSH:

```bash
cd "$HOME/VSCode" &&
bash -n prepare-vscode-docker.sh && bash -n deploy-vscode-research-drive.sh &&
bash prepare-vscode-docker.sh && bash deploy-vscode-research-drive.sh
```

To retrieve the browser password in a **private Ubuntu terminal**:

```bash
sudo sed -n "s/^CODE_SERVER_PASSWORD='\([^']*\)'$/\1/p" "$HOME/VSCode/.env"
```

Do not share this output. Use route B for Marketplace extensions; do not point code-server at the Microsoft Marketplace or install unknown VSIX files.

## B. Remote SSH with Dev Containers

### 1. Prepare Ubuntu and rootless Docker

**From a normal Ubuntu SSH login, not inside a container:** keep the system Docker daemon running if route A uses it. Do not add this account to the `docker` group; it grants root-equivalent access to the system daemon. If it already has that access, have the administrator remove it and reconnect (including restarting any existing SSH VS Code Server for this account). Prefer a dedicated SSH development account with no standing administrative access when practical; the system prerequisites and mount require administrator authorization.

```bash
sudo apt-get update &&
sudo apt-get install --no-install-recommends --no-remove apparmor ca-certificates curl \
  dbus-user-session fuse3 iptables rclone slirp4netns uidmap
```

Check that the account has at least 65,536 subordinate UIDs and GIDs (`getsubids "$(id -un)"` and `getsubids -g "$(id -un)"`). Ask the administrator to allocate unused ranges if missing; do not copy another user's range. Reconnect if the user systemd session is not available. Use **one** installation path:

| VM Docker packages | Rootless installation |
| --- | --- |
| Docker CE from Docker's APT repository | Install `docker-ce-rootless-extras` and `docker-buildx-plugin` from that same repository (`sudo apt-get install --no-remove ...`). Run `dockerd-rootless-setuptool.sh install --force` as your SSH user if rootless Docker is not already set up. The CLI path is `/usr/bin/docker`. |
| Ubuntu `docker.io` (route A default), or no system Docker | Use the standalone per-user install below. Do not replace Ubuntu's packages with Docker CE on a running browser VM. |

**Standalone path only:** Install `docker-buildx` from Ubuntu (`sudo apt-get install --no-remove docker-buildx`). RootlessKit needs a path-specific AppArmor profile on Ubuntu 24.04. In Bash, install this profile once (skip creation if it already exists; have the administrator check it). Do not disable AppArmor or change global user-namespace controls.

```bash
docker_bin="$HOME/.local/src-v10-docker/bin"
profile="/etc/apparmor.d/src-v10-rootlesskit-$(id -u)"
if sudo test -e "$profile"; then
  printf 'Profile already exists; verify it before continuing: %s\n' "$profile"
else
  sudo tee "$profile" >/dev/null <<EOF
abi <abi/4.0>,
include <tunables/global>

"$docker_bin/rootlesskit" flags=(unconfined) {
  userns,
}
EOF
  sudo apparmor_parser -r "$profile"
fi
```

Download [Docker's official rootless installer](https://docs.docker.com/engine/security/rootless/#without-packages) into an approved private directory. Review it against the published [Docker install source](https://github.com/docker/docker-install/blob/master/rootless-install.sh) before running it. Keep both daemons (`FORCE_ROOTLESS_INSTALL=1`); do **not** use `sudo` for this installer:

```bash
cd "$HOME" && curl -fsSL https://get.docker.com/rootless -o src-v10-get-rootless.sh
# Review the downloaded script and continue only if it is approved.
DOCKER_BIN="$HOME/.local/src-v10-docker/bin" FORCE_ROOTLESS_INSTALL=1 sh "$HOME/src-v10-get-rootless.sh"
```

**Both paths:** If desired, enable automatic startup after reboot with `sudo loginctl enable-linger "$(id -un)"`. Then verify the endpoint. Use the same CLI path in VS Code. Do not set `DOCKER_HOST`, `DOCKER_CONTEXT`, or remote overrides for this workflow; persist the context with `context use`.

```bash
docker_cli=/usr/bin/docker
if [ -x "$HOME/.local/src-v10-docker/bin/docker" ]; then
  docker_cli="$HOME/.local/src-v10-docker/bin/docker"
fi
unset DOCKER_HOST DOCKER_CONTEXT
"$docker_cli" context use rootless &&
"$docker_cli" context inspect rootless --format '{{.Endpoints.docker.Host}}' &&
"$docker_cli" info --format '{{range .SecurityOptions}}{{println .}}{{end}}' &&
"$docker_cli" buildx version &&
printf 'VM Docker CLI for VS Code: %s\n' "$docker_cli"
```

Expect `unix:///run/user/YOUR_UID/docker.sock` and `name=rootless`. If either is wrong, stop. Continue to use `sudo docker compose` for route A, not the rootless CLI. When you download the standalone Docker binaries, plan manual security updates for them; unlike APT packages, they are not patched automatically.

### 2. Create the read-only project mount

1. Save [Dockerfile](./src-remote-devcontainer/.devcontainer/Dockerfile), [devcontainer.json](./src-remote-devcontainer/.devcontainer/devcontainer.json), and [setup-src-devcontainer.sh](./src-remote-devcontainer/.devcontainer/setup-src-devcontainer.sh) in a local Windows folder. In **Windows PowerShell** in that folder:

   ```powershell
   $vm = 'USER@VM_HOST'
   ssh $vm 'mkdir -p -m 700 ~/src-remote-devcontainer/.devcontainer'
   if ($LASTEXITCODE -eq 0) {
       scp .\Dockerfile .\devcontainer.json .\setup-src-devcontainer.sh "${vm}:src-remote-devcontainer/.devcontainer/"
   }
   ```

2. In **Ubuntu Bash over SSH**, check `sudo grep -xF user_allow_other /etc/fuse.conf`. If it is absent and the administrator approves enabling the FUSE option, use `sudoedit /etc/fuse.conf` and uncomment/add the exact line `user_allow_other`. The existing browser setup may already have enabled it. This permits users to request `allow_other` on their FUSE mounts; the new mount uses kernel-checked owner/group permissions **and** a private parent directory so the share is not world-readable. Do not proceed if your policy forbids this option.
3. Run the setup. Enter the **view-only link scoped to the project** and its password at the hidden prompts. This creates the separate `src-remote-devcontainer-research-drive.service`, without changing `/srv/research-drive` or the browser mount. The script checks that the FUSE mount is visible to the rootless daemon.

   ```bash
   cd "$HOME/src-remote-devcontainer" &&
   bash -n .devcontainer/setup-src-devcontainer.sh &&
   bash .devcontainer/setup-src-devcontainer.sh
   ```

The pinned image uses GID `57439` inside the container. Rootless Docker maps it to a subordinate GID on Ubuntu; the script reads the daemon's actual mapping. Do not turn on automatic UID/GID rewriting or give the mount broader permissions to make it work. The mount setup is for **one project share per VM**; don't reuse its persistent work volume for unrelated projects.

### 3. Connect VS Code and open the container

1. In [Windows VS Code Desktop](https://code.visualstudio.com/download), install [Remote - SSH](https://marketplace.visualstudio.com/items?itemName=ms-vscode-remote.remote-ssh) and [Dev Containers](https://marketplace.visualstudio.com/items?itemName=ms-vscode-remote.remote-containers). Use the verified host or alias in **Remote-SSH: Connect to Host...**. Set `ForwardAgent no` for that host in your Windows SSH config before connecting. Do not start an SSH agent on the VM for this workspace.
2. In VS Code Settings, set **Dev Containers: Docker Path** (`dev.containers.dockerPath`) to the **VM CLI path** printed above (`/usr/bin/docker` is also fine as the default `docker` if it resolves there). If the setting applies to other sessions, restore it when using a different host. Disable inherited Docker endpoint overrides in Container Tools if installed. Before opening this workspace, disable [automatic Git credential sharing](https://code.visualstudio.com/remote/advancedcontainers/sharing-git-credentials) for this setup. In **User** settings (and **Remote [SSH]** settings if overridden), use:

   ```json
   {
     "dev.containers.copyGitConfig": false,
     "dev.containers.gitCredentialHelperConfigLocation": "none",
     "dev.containers.dockerCredentialHelper": false,
     "dev.containers.githubCLILoginWithToken": false,
     "dev.containers.mountWaylandSocket": false
   }
   ```

   Merge these keys into existing settings; do not replace the settings file. Do not automatically install dotfiles, additional Dev Container Features, or extensions that grant host access. Use a clean VS Code profile if your usual settings inject additional credentials or tooling.
3. In the **SSH window**, select **File > Open Folder** and open `~/src-remote-devcontainer`. Review its configuration and run **Dev Containers: Reopen in Container**. Confirm the status bar says **Dev Container** and the Dev Containers log shows the intended Ubuntu Docker CLI. If it starts outside the expected rootless daemon, stop rather than trusting the session.
4. Select `/opt/conda/bin/python` under **Python: Select Interpreter** and **Python (SRC Dev Container)** in the notebook kernel picker. Use the integrated notebook editor; a public Jupyter server is not required. Copy the notebooks you are authorized to run from `/mnt/research-drive` into `/workspace/work`. Save edits and outputs in `/workspace/work`, not on the share. Back up approved work separately before a VM is deleted; the volume persists through container rebuilds, not VM deletion.

| Where | Marketplace extension IDs |
| --- | --- |
| Windows connection tools | `ms-vscode-remote.remote-ssh`, `ms-vscode-remote.remote-containers` |
| Container: Python | `ms-python.python`, `ms-python.debugpy`, `ms-python.pylint`, `ms-python.vscode-pylance`, `ms-python.vscode-python-envs` |
| Container: Notebooks and data | `ms-toolsai.jupyter`, `ms-toolsai.jupyter-keymap`, `ms-toolsai.jupyter-renderers`, `ms-toolsai.vscode-jupyter-cell-tags`, `ms-toolsai.vscode-jupyter-slideshow`, `ms-toolsai.datawrangler`, `jithurjacob.nbpreviewer` |
| Container: Markdown and web | `bierner.markdown-preview-github-styles`, `christian-kohler.npm-intellisense`, `ritwickdey.liveserver` (not exposed publicly) |
| Opt-in only: Foundry and Azure | `ms-windows-ai-studio.windows-ai-studio`, `ms-azuretools.vscode-azure-github-copilot`, `ms-azuretools.vscode-azure-mcp-server`, `ms-azuretools.vscode-azureresourcegroups` |

The 15 container extensions are requested automatically by `devcontainer.json`. For Foundry/Azure, use a separate trusted session without sensitive data mounted, or explicitly install the approved extensions **in the Dev Container** via the Extensions view and verify they activate there. An SSH-host installation does not make an extension available in a Dev Container. Foundry requires sign-in, an approved project, and any extension-specific runtime; Azure Copilot is not a substitute for GitHub Copilot access or sign-in.

**Migrating from V09:** Skip `setup-src-remote-vscode.sh`. Keep the old SSH environment and `/srv/research-drive` as a fallback if needed; V10 uses a different service and share. Rebuild project dependencies from a reviewed environment specification; don't copy the host's installed Conda directory or put absolute VM interpreter paths into shared settings.

## Verify both on one VM

1. **Ubuntu SSH host:** Run `bash "$HOME/src-remote-devcontainer/.devcontainer/setup-src-devcontainer.sh" --check`. With both windows open, use the rootless CLI selected above to find the Dev Container, then inspect it (paste its ID in place of `CONTAINER_ID`):

   ```bash
   "$docker_cli" ps --filter "label=devcontainer.local_folder=$HOME/src-remote-devcontainer"
   "$docker_cli" inspect --format '{{.Config.User}} privileged={{.HostConfig.Privileged}} ports={{json .HostConfig.PortBindings}}' CONTAINER_ID
   "$docker_cli" inspect --format '{{range .Mounts}}{{println .Destination .RW}}{{end}}' CONTAINER_ID
   ```

   Expect non-root `mambauser`, `privileged=false`, no published ports or Docker socket, `/workspace true` and `/mnt/research-drive false`. VS Code may add its own server volume. Stop if you see a host home or unexpected credential mount.
2. **Dev Container terminal:** Check the real FUSE mount and directory listing, verify writes are denied, then check that the work volume and Python tools work. An empty listing alone is not proof of a mounted share.

   ```bash
   id && test "$(id -u)" -ne 0 &&
   findmnt -rn -M /mnt/research-drive -S src-remote-devcontainer -t fuse.rclone -O ro &&
   timeout 30s ls -A /mnt/research-drive &&
   test ! -S /var/run/docker.sock && test -z "${SSH_AUTH_SOCK:-}" &&
   check=$(mktemp /workspace/work/.write-test.XXXXXXXX) && rm -- "$check" &&
   micromamba --version && python --version && jupyter kernelspec list
   ```

   After the above succeeds, run `LC_ALL=C mktemp /mnt/research-drive/.write-test.XXXXXXXX`. It must fail with **Read-only file system**. If it succeeds, stop and report/remove the exact test file through an authorized route. Open a notebook in `/workspace/work` and verify the selected kernel by running:

   ```python
   import os
   import sys

   assert os.geteuid() != 0
   assert sys.executable == '/opt/conda/bin/python'
   print(sys.version)
   ```

3. **Browser code-server terminal:** If using route A, repeat its check while the Dev Container is open. Run a notebook cell with the browser kernel too:

   ```bash
   grep -E ' /config/research-drive .* - fuse[.]rclone ' /proc/self/mountinfo &&
   ls -A /config/research-drive && /config/anaconda3/bin/python --version
   ```

Repeat the mount checks after a VM reboot or a mount restart. For browser uploads, save a uniquely named test file only if your share permits writing, and verify it in the Research Drive web UI. Route B never uploads to the share.

## LLM and data safety

- Rootless Docker, a non-root user, dropped capabilities, and a read-only scoped mount reduce exposure. Containers share the VM kernel; they are **not** a boundary for running arbitrary untrusted code. Do not mount the whole host home, pass through Docker sockets, add privileges, or forward broad credentials.
- Read-only does **not** prevent disclosure. Treat notebooks, model outputs, tool responses, and documents as untrusted inputs. Mount only approved data, review notebooks before running them, and require approval before agents send data or make changes. Use short-lived, scoped credentials and only approved LLM endpoints. Do not put keys in the image, notebook, or workspace.
- The default container can reach outbound services. Enforce restricted egress through approved infrastructure for connected workloads. For a local-only project, an administrator can review adding `--network=none` to `runArgs` and rebuild; extensions that need network access may no longer install or work. Use a separate VM for higher-risk or untrusted workloads.
- Store environment definitions or approved backups on Research Drive if needed. Keep the live Conda environment, Docker data, and writable work on VM-backed storage; do not run them from WebDAV. Publish reviewed, approved outputs through a separate authorized workflow.

## Troubleshooting and updates

| Symptom | Action |
| --- | --- |
| Rootless Docker fails to start | Check `journalctl --user -u docker -n 50 --no-pager`, subordinate IDs, the AppArmor profile and `systemctl --user status docker`. Follow [Docker's Ubuntu rootless guidance](https://docs.docker.com/engine/security/rootless/troubleshoot/#ubuntu). Do not fall back to rootful Docker for route B. |
| Research Drive denied or unavailable | Check the project share and password. Close the Dev Container, rerun the mount script with `--update` for a different link or rotated password, and check `sudo journalctl -u src-remote-devcontainer-research-drive.service -n 50 --no-pager` locally. Rebuild to rebind the mount; never share unredacted logs. |
| Host lists project but container does not | Run the setup script with `--check`. If only the rootless namespace is stale, close its containers and run `systemctl --user restart docker`, **not** `sudo systemctl restart docker`. Check again, then use **Dev Containers: Rebuild Container**. Do not weaken FUSE permissions. |
| Browser mount empty after a reboot | Confirm `research-drive-rclone.service` and `/srv/code-server/research-drive` are active/mounted. When no saves are pending, run `cd "$HOME/VSCode" && sudo docker compose up -d --no-deps --force-recreate code-server` and repeat the browser FUSE check. If that service instead mounts `/srv/research-drive`, resolve the legacy service conflict as documented in [V09](./visualstudiocode-RD-shared-link-UBUNTU-READMEV09.md#troubleshooting-and-updates). |
| Update Python packages | Review and edit the package list in the [Dockerfile](./src-remote-devcontainer/.devcontainer/Dockerfile); use **Dev Containers: Rebuild Container**. Review and refresh the Debian and Micromamba image digests for security updates. The Conda dependencies are not lockfile-pinned. |
| Pause or roll back V10 | Close the Dev Container, back up the work volume, and stop only `src-remote-devcontainer-research-drive.service` and the user Docker service if it is not used elsewhere. Leave browser Docker, Caddy, and the V09 fallback untouched. |

The SSH project's `rclone.conf` is private on the VM. rclone's obscured password is **not encryption**. [connect-research-drive.sh](./connect-research-drive.sh) is **optional**: it checks WebDAV listing with separate private settings; it does not mount the share and is not called by either route. For browser login password changes, see the [V08 rotation procedure](./visualstudiocode-RD-shared-link-UBUNTU-READMEV08.md#replace-the-password-in-an-existing-env).

## Appendix: Full Bash scripts

Save only the contents of each Bash block under the name shown, with LF line endings. For the two browser scripts, save them together. For the Dev Container mount, save the script next to `devcontainer.json` and `Dockerfile`.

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

### `setup-src-devcontainer.sh`

```bash
#!/usr/bin/env bash
set +x
set -euo pipefail
umask 077

die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

[[ $# -eq 0 || ( $# -eq 1 && ( $1 == --check || $1 == --update ) ) ]] ||
  die 'Usage: bash setup-src-devcontainer.sh [--check | --update]'
(( EUID != 0 )) || die 'Run as the Ubuntu SSH user, without sudo.'
[[ -r /etc/os-release ]] || die 'Ubuntu 24.04 is required.'
# shellcheck source=/dev/null
. /etc/os-release
[[ $ID == ubuntu && $VERSION_ID == 24.04 && -d /run/systemd/system ]] ||
  die 'Run on Ubuntu 24.04 with systemd, in the SSH host terminal, not in a container.'

state_dir="$HOME/.local/share/src-remote-devcontainer"
mount_dir="$state_dir/research-drive"
config="$state_dir/rclone.conf"
mount_name=src-remote-devcontainer
service=src-remote-devcontainer-research-drive.service
unit_file="/etc/systemd/system/$service"
unit_owner="# Managed by setup-src-devcontainer.sh for UID $EUID"
runtime_dir="/run/user/$EUID"
# Fixed mambauser GID in the pinned image; 0 maps to the SSH user's GID.
container_gid=57439

[[ $state_dir =~ ^/[A-Za-z0-9_./-]+$ && $(realpath -m -- "$state_dir") == "$state_dir" ]] ||
  die 'The setup directory must be a local, canonical path without spaces or symlinks.'
[[ ! -w /var/run/docker.sock ]] || die 'This account can access rootful Docker. Remove that access and reconnect before using this setup.'
docker=/usr/bin/docker
if [[ -x $HOME/.local/src-v10-docker/bin/docker ]]; then docker="$HOME/.local/src-v10-docker/bin/docker"; fi
[[ -x $docker ]] || die 'Install the documented Docker CLI on the SSH host first.'
[[ -z ${DOCKER_HOST:-} && -z ${DOCKER_CONTEXT:-} && $("$docker" context show) == rootless &&
   $("$docker" context inspect rootless --format '{{.Endpoints.docker.Host}}') == "unix://$runtime_dir/docker.sock" ]] ||
  die 'Select the local rootless Docker context; remove DOCKER_HOST and conflicting Docker settings.'
security=$("$docker" info --format '{{range .SecurityOptions}}{{println .}}{{end}}') ||
  die 'The rootless Docker daemon is not reachable. Check systemctl --user status docker.'
grep -Fxq name=rootless <<< "$security" || die 'Docker is not rootless. Refusing to continue.'
read -r daemon_pid < "$runtime_dir/dockerd-rootless/child_pid" || die 'Could not read the RootlessKit child PID.'
[[ $daemon_pid =~ ^[1-9][0-9]*$ ]] || die 'Invalid RootlessKit child PID.'
mount_gid=$(awk -v gid="$container_gid" '$1 <= gid && gid < $1 + $3 { print $2 + gid - $1 }' \
  "/proc/$daemon_pid/gid_map") || die 'Could not read the rootless GID map.'
[[ $mount_gid =~ ^[1-9][0-9]*$ && $mount_gid != "$(id -g)" ]] ||
  die 'The fixed container GID must map to a subordinate GID. Check /etc/subgid and RootlessKit.'

mounted_source() {
  findmnt -rnC -M "$mount_dir" -o SOURCE,FSTYPE
}

private_dir() {
  [[ -d $1 && ! -L $1 && -O $1 && $(stat -c '%a' -- "$1") == 700 ]]
}

managed_mount() {
  findmnt -rnC -M "$mount_dir" -S "$mount_name" -t fuse.rclone -O ro "$@" -o TARGET >/dev/null
}

check_mount() {
  private_dir "$state_dir" || die "The mount's parent must be private (700): $state_dir"
  [[ ! -L $mount_dir ]] && managed_mount || die "The read-only Research Drive is not mounted at $mount_dir. Run the setup first."
  [[ $(stat -c '%u:%g:%a' -- "$mount_dir") == "$EUID:$mount_gid:750" ]] ||
    die 'Unexpected mount permissions. Rerun setup with the current rootless GID mapping.'
  timeout --kill-after=5s 30s ls -AU -- "$mount_dir" >/dev/null ||
    die "Could not list Research Drive. Inspect sudo journalctl -u $service -n 50 --no-pager."
  managed_mount -N "$daemon_pid" ||
    die 'Rootless Docker cannot see the live FUSE mount. Restart only the user Docker service after closing its containers, then retry --check.'
  printf 'Rootless Docker can see the read-only Research Drive mount: %s\n' "$mount_dir"
}

if [[ ${1:-} == --check ]]; then
  check_mount
  exit 0
fi

[[ -x /usr/bin/rclone && -c /dev/fuse ]] || die 'Ubuntu rclone and /dev/fuse are required. Install the documented prerequisites.'
sudo -v || die 'An administrator must authorize the system mount setup.'
sudo grep -qxF user_allow_other /etc/fuse.conf || die 'Enable user_allow_other in /etc/fuse.conf as documented, or stop here if your policy forbids it.'
for variable in "${!RCLONE_@}"; do unset "$variable"; done

if [[ ! -e $state_dir && ! -L $state_dir ]]; then install -d -m 700 -- "$state_dir"; fi
private_dir "$state_dir" || die "Setup directory must be a private (700) directory owned by this user: $state_dir"
exec 9< "$state_dir"
flock -n 9 || die 'Another setup is running for this SSH user.'
work_dir=$(mktemp -d -- "$state_dir/.setup.XXXXXXXX")
cleanup() {
  rm -f -- "$work_dir/rclone.conf" "$work_dir/unit"
  rmdir -- "$work_dir"
}
trap cleanup EXIT

if [[ -e $unit_file || -L $unit_file ]]; then
  [[ -f $unit_file && ! -L $unit_file ]] && grep -Fxq -- "$unit_owner" "$unit_file" ||
    die "$service is already managed by another setup or account. It was not changed."
fi
[[ ! -L $mount_dir ]] || die "Refusing to use a symlink as the mount point: $mount_dir"
if source=$(mounted_source); then
  [[ $source == "$mount_name fuse.rclone" && -f $unit_file ]] ||
    die "$mount_dir is already mounted by another setup. It was not changed."
elif [[ -e $mount_dir ]]; then
  private_dir "$mount_dir" || die "Refusing to mount over a non-private directory: $mount_dir"
  contents=$(find "$mount_dir" -mindepth 1 -maxdepth 1 -printf x -quit) || die "Could not inspect $mount_dir."
  [[ -z $contents ]] || die "$mount_dir contains local files. It was not changed."
else
  install -d -m 700 -- "$mount_dir"
fi

if [[ -e $config || -L $config ]]; then
  [[ -f $config && ! -L $config && -O $config && $(stat -c '%a' -- "$config") == 600 ]] ||
    die 'The saved rclone config must be a private (600) regular file owned by this user.'
fi
if [[ ${1:-} == --update || ! -e $config ]]; then
  IFS= read -rs -p 'Read-only Research Drive project share URL (hidden): ' link || die 'No share URL was read.'
  printf '\n' >&2
  [[ $link =~ ^https://hr\.data\.surf\.nl/s/([A-Za-z0-9_-]+)/?$ ]] ||
    die 'Use the full https://hr.data.surf.nl/s/... share link for this project only.'
  token=${BASH_REMATCH[1]}
  unset link
  IFS= read -rs -p 'Share password (Enter if none): ' password || die 'No password input was read.'
  printf '\n' >&2
  [[ $password != *$'\r'* ]] || die 'The share password must be a single line.'
  obscured=''
  if [[ -n $password ]]; then
    obscured=$(/usr/bin/rclone --config /dev/null obscure - <<< "$password" 2>/dev/null) ||
      die 'rclone could not prepare the share password.'
    [[ $obscured =~ ^[A-Za-z0-9_-]+$ ]] || die 'rclone returned an invalid obscured password.'
  fi
  unset password
  cat > "$work_dir/rclone.conf" <<EOF
[research-drive]
type = webdav
url = https://hr.data.surf.nl/public.php/webdav/
vendor = other
user = $token
pass = $obscured
EOF
  unset token obscured
fi

candidate=$config
if [[ -f $work_dir/rclone.conf ]]; then candidate="$work_dir/rclone.conf"; fi
printf 'Checking Research Drive WebDAV access...\n'
if error=$(timeout --kill-after=5s 60s /usr/bin/rclone --config "$candidate" lsf research-drive: \
    --max-depth 1 --retries 1 --low-level-retries 1 --contimeout 10s --timeout 20s 2>&1 >/dev/null); then
  printf 'WebDAV OK: the share can be listed.\n'
else
  status=$?
  case "$error" in
    *'401 Unauthorized'*) die 'WebDAV 401 Unauthorized. Check the share link and password; retry with --update.' ;;
    *'403 Forbidden'*) die 'WebDAV 403 Forbidden. Check whether the share permits listing.' ;;
    *'404 Not Found'*) die 'WebDAV 404 Not Found. Verify the project share still exists.' ;;
    *) die "WebDAV listing failed (exit $status). Check the VM network and share availability." ;;
  esac
fi

cat > "$work_dir/unit" <<EOF
$unit_owner
[Unit]
Description=Read-only SURF Research Drive project mount for VS Code Dev Containers
Wants=network-online.target
After=network-online.target
RequiresMountsFor=$state_dir

[Service]
Type=notify
User=$EUID
Group=$(id -g)
UMask=0077
ExecStart=/usr/bin/rclone --config $config mount research-drive: $mount_dir --devname $mount_name --read-only --allow-other --default-permissions --uid $EUID --gid $mount_gid --dir-perms 0750 --file-perms 0640 --umask 027 --dir-cache-time 1m --poll-interval 0
TimeoutStartSec=75s
Restart=on-failure
RestartSec=5s

[Install]
WantedBy=multi-user.target
EOF

changed=0
if [[ -f $work_dir/rclone.conf ]] || ! cmp -s -- "$work_dir/unit" "$unit_file"; then
  if [[ -f $unit_file ]]; then sudo systemctl stop "$service"; fi
  if [[ -f $work_dir/rclone.conf ]]; then mv -fT -- "$work_dir/rclone.conf" "$config"; fi
  sudo install -m 644 -- "$work_dir/unit" "$unit_file"
  sudo systemctl daemon-reload
  changed=1
fi
if (( changed )) || ! systemctl is-active --quiet "$service" || ! managed_mount; then
  sudo systemctl restart "$service" || die "Mount failed to start. Inspect sudo systemctl status $service --no-pager."
fi
check_mount
sudo systemctl enable "$service"
```
