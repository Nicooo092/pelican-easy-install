#!/bin/bash
#
# pelican-easy-install shared library
# Sourced by install.sh, installers/panel.sh and installers/wings.sh.
# Not meant to be executed directly.

# ------------------------------------------------------------------
# Output helpers
# ------------------------------------------------------------------

COLOR_RED='\033[0;31m'
COLOR_GREEN='\033[0;32m'
COLOR_YELLOW='\033[1;33m'
COLOR_CYAN='\033[0;36m'
COLOR_NC='\033[0m'

output() {
  echo -e "* $1"
}

success() {
  echo -e "${COLOR_GREEN}* $1${COLOR_NC}"
}

warning() {
  echo -e "${COLOR_YELLOW}* $1${COLOR_NC}"
}

error() {
  echo -e "${COLOR_RED}* $1${COLOR_NC}" 1>&2
}

info() {
  echo -e "${COLOR_CYAN}* $1${COLOR_NC}"
}

print_brake() {
  local n=$1
  for ((i = 0; i < n; i++)); do
    echo -n "#"
  done
  echo ""
}

# ------------------------------------------------------------------
# Root / architecture checks
# ------------------------------------------------------------------

check_root() {
  if [ "$(id -u)" -ne 0 ]; then
    error "This script must be run as root (or with sudo)."
    exit 1
  fi
}

check_arch() {
  case "$(uname -m)" in
    x86_64) WINGS_ARCH="amd64" ;;
    aarch64 | arm64) WINGS_ARCH="arm64" ;;
    *)
      error "Unsupported architecture: $(uname -m). Only x86_64 and arm64 are supported."
      exit 1
      ;;
  esac
  export WINGS_ARCH
}

# ------------------------------------------------------------------
# OS detection / support matrix
# ------------------------------------------------------------------

detect_os() {
  if [ ! -f /etc/os-release ]; then
    error "Cannot detect OS: /etc/os-release not found."
    exit 1
  fi
  # shellcheck disable=SC1091
  . /etc/os-release
  OS_ID="$ID"
  OS_VERSION="$VERSION_ID"
  export OS_ID OS_VERSION
}

require_os_supported() {
  detect_os
  case "$OS_ID" in
    ubuntu)
      case "$OS_VERSION" in
        22.04 | 24.04) return 0 ;;
      esac
      ;;
    debian)
      case "$OS_VERSION" in
        11 | 12) return 0 ;;
      esac
      ;;
  esac

  error "Unsupported OS: ${OS_ID:-unknown} ${OS_VERSION:-unknown}."
  error "pelican-easy-install only supports Ubuntu 22.04/24.04 and Debian 11/12."
  exit 1
}

# Sets up a PHP 8.3 apt source, since it isn't in the default repos on
# every supported OS (notably Debian, and older Ubuntu point releases).
php_repo_setup() {
  case "$OS_ID" in
    ubuntu)
      output "Adding the ondrej/php PPA for PHP 8.3..."
      apt_install software-properties-common ca-certificates lsb-release apt-transport-https
      add-apt-repository -y ppa:ondrej/php >/dev/null
      apt_update
      ;;
    debian)
      output "Adding the sury.org PHP 8.3 repository..."
      apt_install ca-certificates curl lsb-release gnupg2 apt-transport-https
      mkdir -p /etc/apt/keyrings
      curl -fsSL -o /etc/apt/keyrings/deb.sury.org-php.gpg https://packages.sury.org/php/apt.gpg
      echo "deb [signed-by=/etc/apt/keyrings/deb.sury.org-php.gpg] https://packages.sury.org/php/ $(lsb_release -sc) main" \
        >/etc/apt/sources.list.d/php.list
      apt_update
      ;;
  esac
}

# ------------------------------------------------------------------
# Package management
# ------------------------------------------------------------------

apt_update() {
  DEBIAN_FRONTEND=noninteractive apt-get update -y -qq
}

apt_install() {
  DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "$@"
}

# ------------------------------------------------------------------
# Prompt helpers
# ------------------------------------------------------------------

# required_input <var_name> <prompt> [default]
required_input() {
  local __resultvar=$1
  local prompt=$2
  local default=${3:-}
  local input

  while true; do
    if [ -n "$default" ]; then
      read -rp "$prompt [$default]: " input
      input=${input:-$default}
    else
      read -rp "$prompt: " input
    fi

    if [ -n "$input" ]; then
      printf -v "$__resultvar" '%s' "$input"
      return 0
    fi
    warning "This field is required."
  done
}

# email_input <var_name> <prompt>
email_input() {
  local __resultvar=$1
  local prompt=$2
  local input

  while true; do
    read -rp "$prompt: " input
    if [[ "$input" =~ ^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$ ]]; then
      printf -v "$__resultvar" '%s' "$input"
      return 0
    fi
    warning "Please enter a valid email address."
  done
}

# password_input <var_name> <prompt> [min_length=8]
password_input() {
  local __resultvar=$1
  local prompt=$2
  local minlen=${3:-8}
  local pass pass2

  while true; do
    read -rsp "$prompt: " pass
    echo ""
    if [ ${#pass} -lt "$minlen" ]; then
      warning "Password must be at least $minlen characters."
      continue
    fi
    read -rsp "Confirm password: " pass2
    echo ""
    if [ "$pass" != "$pass2" ]; then
      warning "Passwords did not match, try again."
      continue
    fi
    printf -v "$__resultvar" '%s' "$pass"
    return 0
  done
}

# yesno <prompt> [default=y]
yesno() {
  local prompt=$1
  local default=${2:-y}
  local suffix="[Y/n]"
  local input

  [ "$default" = "n" ] && suffix="[y/N]"
  read -rp "$prompt $suffix: " input
  input=${input:-$default}
  case "$input" in
    [Yy]*) return 0 ;;
    *) return 1 ;;
  esac
}

# gen_password [length=24]
gen_password() {
  local len=${1:-24}
  # `head -c` closing the pipe as soon as it has enough bytes sends SIGPIPE
  # to `tr` (it's still trying to write more from the unbounded /dev/urandom
  # stream) -- that's expected and harmless here, but with `pipefail` active
  # it would otherwise be reported as a failure and abort the script.
  tr -dc 'A-Za-z0-9' </dev/urandom | head -c "$len" || true
}

# ------------------------------------------------------------------
# Validation helpers
# ------------------------------------------------------------------

valid_fqdn_or_ip() {
  local value=$1
  local ip_regex='^([0-9]{1,3}\.){3}[0-9]{1,3}$'
  local fqdn_regex='^([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,}$'
  [[ "$value" =~ $ip_regex ]] || [[ "$value" =~ $fqdn_regex ]]
}

valid_port() {
  local value=$1
  [[ "$value" =~ ^[0-9]+$ ]] && [ "$value" -ge 1 ] && [ "$value" -le 65535 ]
}

# ------------------------------------------------------------------
# Network / release helpers
# ------------------------------------------------------------------

# download_file <url> <dest>
download_file() {
  local url=$1
  local dest=$2
  if ! curl -fsSL -o "$dest" "$url"; then
    error "Failed to download: $url"
    exit 1
  fi
}

# ------------------------------------------------------------------
# systemd helper
# ------------------------------------------------------------------

# service_enable_now <service_name>
service_enable_now() {
  local svc=$1
  systemctl enable --now "$svc" >/dev/null
  sleep 2
  if ! systemctl is-active --quiet "$svc"; then
    error "$svc did not start correctly. Recent logs:"
    journalctl -u "$svc" --no-pager -n 30
    exit 1
  fi
}

# ------------------------------------------------------------------
# Laravel .env helper
# ------------------------------------------------------------------

# ensure_env_key <env_file> <KEY> <value>
# Idempotent upsert: replaces the line if KEY already exists, appends otherwise.
ensure_env_key() {
  local file=$1
  local key=$2
  local value=$3

  if grep -qE "^${key}=" "$file" 2>/dev/null; then
    sed -i "s|^${key}=.*|${key}=${value}|" "$file"
  else
    echo "${key}=${value}" >>"$file"
  fi
}
