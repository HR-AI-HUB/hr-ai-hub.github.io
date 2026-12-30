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
