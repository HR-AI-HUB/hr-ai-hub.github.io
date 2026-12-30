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
