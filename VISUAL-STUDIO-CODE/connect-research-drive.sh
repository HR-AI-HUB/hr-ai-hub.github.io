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
