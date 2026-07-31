#!/bin/bash
#
# Pelican Panel installer.
# Expects lib/lib.sh to already be sourced (install.sh does this).

PANEL_DIR="/var/www/pelican"

# ------------------------------------------------------------------
# Prompts
# ------------------------------------------------------------------

gather_panel_input() {
  print_brake 60
  output "Pelican Panel installation"
  print_brake 60

  required_input FQDN "Domain name for the panel (e.g. panel.example.com) or this server's public IP"

  LETSENCRYPT="n"
  if [[ ! "$FQDN" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then
    if yesno "Configure free SSL via Let's Encrypt for $FQDN?" y; then
      LETSENCRYPT="y"
      email_input LE_EMAIL "Email address for Let's Encrypt renewal notices"
    fi
  else
    warning "SSL requires a real domain pointing at this server; skipping since you entered an IP."
  fi

  required_input DB_NAME "Database name" "panel"
  required_input DB_USER "Database username" "pelican"
  DB_PASSWORD=$(gen_password 32)
  output "Generated database password: $DB_PASSWORD"

  email_input ADMIN_EMAIL "Admin account email"
  required_input ADMIN_USERNAME "Admin account username" "admin"
  if yesno "Auto-generate the admin password?" y; then
    ADMIN_PASSWORD=$(gen_password 16)
    output "Generated admin password: $ADMIN_PASSWORD"
  else
    password_input ADMIN_PASSWORD "Admin account password"
  fi

  local detected_tz
  detected_tz=$(cat /etc/timezone 2>/dev/null || echo "UTC")
  required_input TIMEZONE "Timezone" "$detected_tz"

  print_brake 60
  output "Summary:"
  if [ "$LETSENCRYPT" = "y" ]; then
    output "  Panel URL:      https://${FQDN}"
  else
    output "  Panel URL:      http://${FQDN}"
  fi
  output "  Database:       ${DB_NAME} / ${DB_USER}"
  output "  Admin account:  ${ADMIN_USERNAME} <${ADMIN_EMAIL}>"
  output "  Timezone:       ${TIMEZONE}"
  print_brake 60

  yesno "Proceed with installation?" y || {
    output "Aborted."
    exit 0
  }
}

# ------------------------------------------------------------------
# Install steps (each one verified by hand against a real Ubuntu 24.04 VPS)
# ------------------------------------------------------------------

install_dependencies() {
  output "Updating package lists..."
  apt_update
  php_repo_setup
  output "Installing nginx, MariaDB, Redis, PHP 8.3 and extensions..."
  apt_install curl wget tar unzip git nginx mariadb-server redis-server \
    php8.3-cli php8.3-fpm php8.3-gd php8.3-mysql php8.3-mbstring php8.3-bcmath \
    php8.3-xml php8.3-curl php8.3-zip php8.3-intl php8.3-sqlite3
  systemctl enable --now mariadb redis-server php8.3-fpm >/dev/null
}

install_composer() {
  output "Installing Composer..."
  curl -sS https://getcomposer.org/installer | php -- --install-dir=/usr/local/bin --filename=composer >/dev/null
}

download_panel() {
  output "Downloading the latest Pelican Panel release..."
  mkdir -p "$PANEL_DIR"
  curl -sL https://github.com/pelican-dev/panel/releases/latest/download/panel.tar.gz | tar -xz -C "$PANEL_DIR"
}

composer_install_panel() {
  output "Installing PHP dependencies via Composer (this can take a few minutes)..."
  (cd "$PANEL_DIR" && COMPOSER_ALLOW_SUPERUSER=1 composer install --no-dev --optimize-autoloader --no-interaction)
}

setup_database() {
  output "Creating the MariaDB database and user..."
  mariadb -e "CREATE DATABASE IF NOT EXISTS \`${DB_NAME}\`;"
  mariadb -e "CREATE USER IF NOT EXISTS '${DB_USER}'@'127.0.0.1' IDENTIFIED BY '${DB_PASSWORD}';"
  mariadb -e "GRANT ALL PRIVILEGES ON \`${DB_NAME}\`.* TO '${DB_USER}'@'127.0.0.1';"
  mariadb -e "FLUSH PRIVILEGES;"
}

configure_env() {
  output "Configuring the environment..."
  (
    cd "$PANEL_DIR" || exit 1
    php artisan key:generate --force -n

    local scheme="http"
    [ "$LETSENCRYPT" = "y" ] && scheme="https"
    ensure_env_key .env APP_URL "${scheme}://${FQDN}"
    ensure_env_key .env APP_TIMEZONE "${TIMEZONE}"

    # p:environment:database is known to not reliably persist every DB_* key
    # on its own (verified by hand) -- run it, then enforce the values
    # ourselves so the panel definitely comes up correctly either way.
    php artisan p:environment:database --driver=mariadb --host=127.0.0.1 --port=3306 \
      --database="${DB_NAME}" --username="${DB_USER}" --password="${DB_PASSWORD}" -n || true

    ensure_env_key .env DB_CONNECTION mariadb
    ensure_env_key .env DB_HOST 127.0.0.1
    ensure_env_key .env DB_PORT 3306
    ensure_env_key .env DB_DATABASE "${DB_NAME}"
    ensure_env_key .env DB_USERNAME "${DB_USER}"
    ensure_env_key .env DB_PASSWORD "${DB_PASSWORD}"
    ensure_env_key .env CACHE_STORE redis
    ensure_env_key .env SESSION_DRIVER redis
    ensure_env_key .env QUEUE_CONNECTION redis
    ensure_env_key .env REDIS_HOST 127.0.0.1
    ensure_env_key .env REDIS_PORT 6379

    php artisan config:clear
  )
}

run_migrations() {
  output "Running database migrations..."
  (cd "$PANEL_DIR" && php artisan migrate --seed --force)
}

create_admin_user() {
  output "Creating the admin account..."
  (cd "$PANEL_DIR" && php artisan p:user:make --email="${ADMIN_EMAIL}" --username="${ADMIN_USERNAME}" --password="${ADMIN_PASSWORD}" --admin=1 -n)
}

set_permissions() {
  output "Setting file permissions..."
  chmod -R 755 "$PANEL_DIR"/storage/* "$PANEL_DIR"/bootstrap/cache/
  chown -R www-data:www-data "$PANEL_DIR"
}

configure_nginx() {
  output "Configuring nginx..."
  cat >/etc/nginx/sites-available/pelican.conf <<'NGINXEOF'
server {
    listen 80;
    server_name __FQDN__;

    root /var/www/pelican/public;
    index index.html index.htm index.php;
    charset utf-8;

    location / {
        try_files $uri $uri/ /index.php?$query_string;
    }

    location = /favicon.ico { access_log off; log_not_found off; }
    location = /robots.txt  { access_log off; log_not_found off; }

    access_log off;
    error_log  /var/log/nginx/pelican.app-error.log error;

    client_max_body_size 100m;
    client_body_timeout 120s;

    sendfile off;

    location ~ \.php$ {
        fastcgi_split_path_info ^(.+\.php)(/.+)$;
        fastcgi_pass unix:/run/php/php8.3-fpm.sock;
        fastcgi_index index.php;
        include fastcgi_params;
        fastcgi_param PHP_VALUE "upload_max_filesize = 100M \n post_max_size=100M";
        fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;
        fastcgi_param HTTP_PROXY "";
        fastcgi_intercept_errors off;
        fastcgi_buffer_size 16k;
        fastcgi_buffers 4 16k;
        fastcgi_connect_timeout 300;
        fastcgi_send_timeout 300;
        fastcgi_read_timeout 300;
    }

    location ~ /\.ht {
        deny all;
    }
}
NGINXEOF
  sed -i "s|__FQDN__|${FQDN}|" /etc/nginx/sites-available/pelican.conf
  rm -f /etc/nginx/sites-enabled/default
  ln -sf /etc/nginx/sites-available/pelican.conf /etc/nginx/sites-enabled/pelican.conf
  nginx -t
  systemctl reload nginx
}

configure_queue_worker() {
  output "Setting up the queue worker..."
  (cd "$PANEL_DIR" && { php artisan p:environment:queue-service -n --overwrite 2>/dev/null || php artisan p:environment:queue-service -n; })

  local unit="pelican-queue.service"
  if [ ! -f "/etc/systemd/system/${unit}" ]; then
    unit=$(systemctl list-unit-files 2>/dev/null | awk '/pelican|pteroq/{print $1; exit}')
  fi
  if [ -z "$unit" ]; then
    error "Could not locate the queue worker systemd unit generated by p:environment:queue-service."
    exit 1
  fi
  systemctl daemon-reload
  service_enable_now "$unit"
}

configure_cron() {
  output "Installing the scheduler cron job..."
  local cron_line="* * * * * php ${PANEL_DIR}/artisan schedule:run >> /dev/null 2>&1"
  (
    crontab -u www-data -l 2>/dev/null | grep -v 'schedule:run'
    echo "$cron_line"
  ) | crontab -u www-data -

  if ! crontab -u www-data -l 2>/dev/null | grep -q 'schedule:run'; then
    error "Failed to install the www-data cron job for the scheduler."
    exit 1
  fi
}

configure_ssl() {
  [ "$LETSENCRYPT" = "y" ] || return 0
  output "Requesting a Let's Encrypt certificate for ${FQDN}..."
  apt_install certbot python3-certbot-nginx
  certbot --nginx -d "${FQDN}" --non-interactive --agree-tos -m "${LE_EMAIL}" --redirect
}

print_next_steps() {
  local scheme="http"
  [ "$LETSENCRYPT" = "y" ] && scheme="https"
  print_brake 60
  success "Pelican Panel installed successfully!"
  print_brake 60
  output "Panel URL:      ${scheme}://${FQDN}"
  output "Admin username: ${ADMIN_USERNAME}"
  output "Admin email:    ${ADMIN_EMAIL}"
  output "Admin password: ${ADMIN_PASSWORD}"
  output "DB password:    ${DB_PASSWORD}  (save this, it is not shown again)"
  print_brake 60
  warning "Before installing Wings, log into the panel and:"
  warning "  1. Create a Location:            Admin -> Locations -> Create New"
  warning "  2. Create an Application API key: Admin -> your account -> API Credentials"
  warning "  Neither step can be automated from the CLI in current Pelican Panel."
  print_brake 60
}

perform_install() {
  install_dependencies
  install_composer
  download_panel
  composer_install_panel
  setup_database
  configure_env
  run_migrations
  create_admin_user
  set_permissions
  configure_nginx
  configure_queue_worker
  configure_cron
  configure_ssl
  print_next_steps
}

# ------------------------------------------------------------------
# Optional convenience for the "install both on this machine" flow.
# Still requires a Location to have been created via the Panel UI first
# (there is no CLI/API to create Locations in current Pelican Panel).
# ------------------------------------------------------------------

create_node_via_cli() {
  local location_id=$1
  local name=$2
  local node_fqdn=$3
  local node_scheme=$4

  (
    cd "$PANEL_DIR" || exit 1
    php artisan p:node:make \
      --name="$name" \
      --description="Created by pelican-easy-install" \
      --locationId="$location_id" \
      --fqdn="$node_fqdn" \
      --public=1 \
      --scheme="$node_scheme" \
      --proxy=0 \
      --maintenance=0 \
      --maxMemory=0 \
      --overallocateMemory=0 \
      --maxDisk=0 \
      --overallocateDisk=0 \
      --maxCpu=0 \
      --overallocateCpu=0 \
      --uploadSize=100 \
      --daemonListeningPort=8080 \
      --daemonConnectingPort=8080 \
      --daemonSFTPPort=2022 \
      --daemonSFTPAlias="$node_fqdn" \
      --daemonBase=/var/lib/pelican/volumes \
      -n
  ) >&2

  mariadb -N -e "SELECT id FROM \`${DB_NAME}\`.nodes WHERE fqdn='${node_fqdn}' ORDER BY id DESC LIMIT 1;"
}
