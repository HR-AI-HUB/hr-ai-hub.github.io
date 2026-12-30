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
