#!/bin/bash
#
# pelican-easy-install
# https://github.com/Nicooo092/pelican-easy-install
#
# One-line usage:
#   bash <(curl -fsSL https://raw.githubusercontent.com/Nicooo092/pelican-easy-install/main/install.sh)
#
# For local testing from a checked-out copy of this repo:
#   PELICAN_INSTALLER_LOCAL=1 bash install.sh

set -euo pipefail

GITHUB_REPO="Nicooo092/pelican-easy-install"
GITHUB_BRANCH="main"
GITHUB_RAW="https://raw.githubusercontent.com/${GITHUB_REPO}/${GITHUB_BRANCH}"

WORKDIR=""

cleanup() {
  # A trap's own exit status otherwise overrides the script's real one --
  # e.g. `[ -n "$WORKDIR" ] && rm ...` returns 1 when WORKDIR is empty (the
  # PELICAN_INSTALLER_LOCAL=1 case), clobbering an intentional `exit 0`
  # from deeper in the call stack. Plain if/fi always returns 0 here instead.
  if [ -n "$WORKDIR" ]; then
    rm -rf "$WORKDIR"
  fi
}
trap cleanup EXIT

load_scripts() {
  if [ "${PELICAN_INSTALLER_LOCAL:-0}" = "1" ]; then
    local base
    base="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    # shellcheck disable=SC1091
    . "${base}/lib/lib.sh"
    PANEL_SCRIPT="${base}/installers/panel.sh"
    WINGS_SCRIPT="${base}/installers/wings.sh"
  else
    WORKDIR=$(mktemp -d)
    curl -fsSL -o "${WORKDIR}/lib.sh" "${GITHUB_RAW}/lib/lib.sh"
    curl -fsSL -o "${WORKDIR}/panel.sh" "${GITHUB_RAW}/installers/panel.sh"
    curl -fsSL -o "${WORKDIR}/wings.sh" "${GITHUB_RAW}/installers/wings.sh"
    # shellcheck disable=SC1091
    . "${WORKDIR}/lib.sh"
    PANEL_SCRIPT="${WORKDIR}/panel.sh"
    WINGS_SCRIPT="${WORKDIR}/wings.sh"
  fi
}

banner() {
  print_brake 60
  echo "  pelican-easy-install"
  echo "  https://github.com/${GITHUB_REPO}"
  print_brake 60
}

main_menu() {
  echo "" >&2
  echo "What would you like to install?" >&2
  echo "  [1] Pelican Panel" >&2
  echo "  [2] Wings" >&2
  echo "  [3] Both (Panel + Wings on this machine)" >&2
  echo "  [0] Exit" >&2
  echo "" >&2
  local choice
  read -rp "Enter your choice [1-3, 0]: " choice
  echo "$choice"
}

run_panel() {
  # shellcheck disable=SC1090
  . "$PANEL_SCRIPT"
  gather_panel_input
  perform_install
}

run_wings() {
  # shellcheck disable=SC1090
  . "$WINGS_SCRIPT"
  gather_wings_input
  perform_install
}

# Only used right after a same-machine "Both" install. Verified by hand:
# current Pelican Panel has no "Location" concept left at all, so creating
# the Node via the CLI has no real prerequisite -- no Panel UI step needed
# for this part, unlike a standalone Wings install on a separate machine.
create_node_for_this_machine() {
  echo ""
  output "Creating the Wings node for this machine via the CLI..."
  local node_scheme="http"
  [ "$LETSENCRYPT" = "y" ] && node_scheme="https"

  local new_id
  new_id=$(create_node_via_cli "Node01" "$FQDN" "$node_scheme")
  if [[ "$new_id" =~ ^[0-9]+$ ]]; then
    success "Node created with ID ${new_id}."
    # Consumed by gather_wings_input() in installers/wings.sh, sourced
    # later on in run_wings() -- shellcheck can't see across that.
    # shellcheck disable=SC2034
    PRESET_NODE_ID="$new_id"
    # shellcheck disable=SC2034
    if [ "$LETSENCRYPT" = "y" ]; then
      PRESET_PANEL_URL="https://${FQDN}"
    else
      PRESET_PANEL_URL="http://${FQDN}"
    fi
  else
    warning "Could not confirm the new node's ID automatically."
    warning "Create it via Admin -> Nodes in the panel instead when Wings asks for it."
  fi
}

main() {
  load_scripts
  check_root
  require_os_supported
  banner

  local choice
  choice=$(main_menu)
  case "$choice" in
    1)
      run_panel
      ;;
    2)
      run_wings
      ;;
    3)
      run_panel
      create_node_for_this_machine
      echo ""
      print_brake 60
      output "Now installing Wings on this same machine."
      print_brake 60
      run_wings
      ;;
    0)
      exit 0
      ;;
    *)
      error "Invalid choice."
      exit 1
      ;;
  esac
}

main
