#!/bin/bash
#
# Pelican Wings installer.
# Expects lib/lib.sh to already be sourced (install.sh does this).
#
# NOTE: this needs a Node already created in the Panel (via its web UI, or
# via `p:node:make` if you have shell access to the Panel box -- see
# create_node_via_cli() in installers/panel.sh) and an Application API key
# (web UI only -- current Pelican Panel has no CLI/API for creating one).

# ------------------------------------------------------------------
# Prompts
# ------------------------------------------------------------------

gather_wings_input() {
  print_brake 60
  output "Wings installation"
  print_brake 60

  if [ -n "${PRESET_NODE_ID:-}" ]; then
    output "Using the node (ID ${PRESET_NODE_ID}) created earlier in this session."
  else
    warning "Wings needs an existing Node and an Application API key from the Panel."
    warning "Current Pelican Panel has no command-line or API way to create an API key."
    if ! yesno "Have you already got both a Node ID and an Application API key?" y; then
      output "Go create them first, then re-run this installer:"
      output "  1. Admin -> Nodes -> Create New (note the Node ID shown in its URL)"
      output "  2. Admin -> your account -> API Credentials -> Create Application API Key"
      exit 0
    fi
  fi

  required_input PANEL_URL "Panel base URL (e.g. https://panel.example.com)" "${PRESET_PANEL_URL:-}"
  required_input API_TOKEN "Application API token (starts with papp_ or peli_)"
  if [[ ! "$API_TOKEN" =~ ^(peli|papp)_[A-Za-z0-9]{20,}$ ]]; then
    warning "That doesn't look like a typical Application API token, but continuing anyway."
  fi

  required_input NODE_ID "Node ID (the number shown in the node's URL in the panel)" "${PRESET_NODE_ID:-}"
  if ! [[ "$NODE_ID" =~ ^[0-9]+$ ]]; then
    error "Node ID must be numeric."
    exit 1
  fi

  SEPARATE_FQDN="n"
  if yesno "Does Wings use its own domain name with its own SSL certificate (recommended for production)?" y; then
    SEPARATE_FQDN="y"
    required_input WINGS_FQDN "Domain name for Wings (e.g. node1.example.com)"
    email_input LE_EMAIL "Email address for Let's Encrypt renewal notices"
  fi

  print_brake 60
  output "Summary:"
  output "  Panel URL: ${PANEL_URL}"
  output "  Node ID:   ${NODE_ID}"
  if [ "$SEPARATE_FQDN" = "y" ]; then
    output "  Wings URL: https://${WINGS_FQDN}:8080"
  else
    output "  Wings URL: http://$(hostname -I | awk '{print $1}'):8080"
  fi
  print_brake 60

  yesno "Proceed with installation?" y || {
    output "Aborted."
    exit 0
  }
}

# ------------------------------------------------------------------
# Install steps (each one verified by hand against a real Ubuntu 24.04 VPS)
# ------------------------------------------------------------------

install_docker() {
  if command -v docker >/dev/null 2>&1; then
    output "Docker is already installed, skipping."
  else
    output "Installing Docker..."
    curl -sSL https://get.docker.com/ | CHANNEL=stable sh
  fi
  service_enable_now docker
}

download_wings_binary() {
  output "Downloading the latest Wings release for ${WINGS_ARCH}..."
  mkdir -p /etc/pelican /var/run/wings
  curl -sL -o /usr/local/bin/wings "https://github.com/pelican-dev/wings/releases/latest/download/wings_linux_${WINGS_ARCH}"
  chmod +x /usr/local/bin/wings
}

write_systemd_unit() {
  output "Writing the Wings systemd service..."
  cat >/etc/systemd/system/wings.service <<'EOF'
[Unit]
Description=Wings Daemon
After=docker.service
Requires=docker.service
PartOf=docker.service

[Service]
User=root
WorkingDirectory=/etc/pelican
LimitNOFILE=4096
PIDFile=/var/run/wings/daemon.pid
ExecStart=/usr/local/bin/wings
Restart=on-failure
StartLimitInterval=180
StartLimitBurst=30
RestartSec=5s

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
}

write_nginx_acme_stub() {
  local fqdn=$1
  mkdir -p /var/www/certbot
  cat >/etc/nginx/sites-available/wings-acme.conf <<'NGINXEOF'
server {
    listen 80;
    server_name __FQDN__;

    location /.well-known/acme-challenge/ {
        root /var/www/certbot;
    }

    location / {
        return 404;
    }
}
NGINXEOF
  sed -i "s|__FQDN__|${fqdn}|" /etc/nginx/sites-available/wings-acme.conf
  ln -sf /etc/nginx/sites-available/wings-acme.conf /etc/nginx/sites-enabled/wings-acme.conf
  nginx -t
  systemctl reload-or-restart nginx
}

issue_wings_cert() {
  [ "$SEPARATE_FQDN" = "y" ] || return 0
  output "Requesting a Let's Encrypt certificate for ${WINGS_FQDN}..."
  apt_install certbot

  if command -v nginx >/dev/null 2>&1 && systemctl is-active --quiet nginx; then
    # Panel + Wings on the same box: nginx already owns port 80, so use the
    # webroot method (same approach we validated for node1.naroxy.fr).
    write_nginx_acme_stub "$WINGS_FQDN"
    certbot certonly --webroot -w /var/www/certbot -d "${WINGS_FQDN}" --non-interactive --agree-tos -m "${LE_EMAIL}"
  else
    # Standalone Wings box with nothing on port 80.
    certbot certonly --standalone -d "${WINGS_FQDN}" --non-interactive --agree-tos -m "${LE_EMAIL}"
  fi
}

run_wings_configure() {
  output "Fetching node configuration from the panel..."
  if ! wings configure --panel-url "${PANEL_URL}" --token "${API_TOKEN}" --node "${NODE_ID}" \
    --config-path /etc/pelican/config.yml --override; then
    error "wings configure failed."
    error "Check that the panel URL, API token and node ID are correct, and that this"
    error "machine can reach ${PANEL_URL} over the network."
    exit 1
  fi
}

patch_ssl_into_config() {
  [ "$SEPARATE_FQDN" = "y" ] || return 0
  output "Enabling SSL in Wings' config.yml..."
  local cert="/etc/letsencrypt/live/${WINGS_FQDN}/fullchain.pem"
  local key="/etc/letsencrypt/live/${WINGS_FQDN}/privkey.pem"

  # "enabled: false" appears more than once in config.yml (rootless, quotas,
  # storage_pool, ...), so restrict this replacement to the api.ssl block.
  sed -i '/ssl:/,/^\s*key:/{s/enabled: false/enabled: true/}' /etc/pelican/config.yml
  # cert:/key: under api.ssl are the only lines with those exact keys, so a
  # plain match-by-key-name is safe regardless of whatever value was there.
  sed -i "s|^\(\s*\)cert:.*|\1cert: ${cert}|" /etc/pelican/config.yml
  sed -i "s|^\(\s*\)key:.*|\1key: ${key}|" /etc/pelican/config.yml
}

validate_config() {
  output "Validating config.yml..."
  apt_install python3-yaml >/dev/null 2>&1 || true
  if command -v python3 >/dev/null 2>&1 && python3 -c "import yaml" >/dev/null 2>&1; then
    if ! python3 -c "import yaml; yaml.safe_load(open('/etc/pelican/config.yml'))"; then
      error "config.yml is not valid YAML after our edits. Aborting before starting Wings."
      exit 1
    fi
  else
    warning "python3-yaml isn't available, skipping config.yml validation."
  fi
}

start_wings() {
  output "Starting Wings..."
  service_enable_now wings
  # `|| true`: head cutting the pipe at 15 lines can SIGPIPE systemctl,
  # which would otherwise be fatal under pipefail for what's just a status
  # display.
  systemctl status wings --no-pager -l | head -n 15 || true
}

print_next_steps() {
  print_brake 60
  success "Wings installed successfully!"
  print_brake 60
  output "Check that the node shows as connected in the Panel (Admin -> Nodes)."
  output "If it doesn't connect, check: journalctl -u wings -n 50"
  print_brake 60
}

perform_install() {
  check_arch
  install_docker
  download_wings_binary
  write_systemd_unit
  issue_wings_cert
  run_wings_configure
  patch_ssl_into_config
  validate_config
  start_wings
  print_next_steps
}
