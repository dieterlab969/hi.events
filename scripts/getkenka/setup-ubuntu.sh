#!/usr/bin/env bash
set -euo pipefail
umask 027

source_dir=$(cd -- "$(dirname -- "$0")" && pwd)
root=/var/www/getkenka/.deploy
php_version=$(dpkg-query -W -f='${Version}' php8.3-common)
DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "php8.3-pgsql=$php_version" postgresql-16 jq
systemctl enable --now postgresql

install -d -o sysuser -g www-data -m 2750 "$root" "$root/bin" "$root/shared" "$root/releases"
install -d -o sysuser -g www-data -m 2750 "$root/shared/storage"
install -o sysuser -g www-data -m 0755 "$source_dir/deploy-release.sh" "$source_dir/ssh-deploy.sh" "$root/bin/"

if [[ ! -e "$root/shared/backend.env" ]]; then
    key=$(openssl rand -base64 32)
    jwt=$(openssl rand -hex 32)
    password=$(openssl rand -hex 32)
    install -o sysuser -g www-data -m 0600 /dev/null "$root/shared/backend.env"
    cat > "$root/shared/backend.env" <<EOF
APP_NAME=GETKENKA
APP_ENV=production
APP_DEBUG=false
APP_KEY=base64:$key
APP_URL=https://getkenka.com
APP_FRONTEND_URL=https://getkenka.com
APP_CDN_URL=https://getkenka.com/storage
APP_TRUSTED_PROXIES=127.0.0.1,10.0.0.1
APP_SAAS_MODE_ENABLED=false
CORS_ALLOWED_ORIGINS=https://getkenka.com,https://www.getkenka.com
SESSION_SECURE_COOKIE=true
DB_CONNECTION=pgsql
DB_HOST=127.0.0.1
DB_PORT=5432
DB_DATABASE=getkenka
DB_USERNAME=getkenka
DB_PASSWORD=$password
JWT_SECRET=$jwt
JWT_ALGO=HS256
FILESYSTEM_PUBLIC_DISK=public
FILESYSTEM_PRIVATE_DISK=local
QUEUE_CONNECTION=sync
CACHE_DRIVER=file
SESSION_DRIVER=file
MAIL_MAILER=log
MAIL_FROM_ADDRESS=no-reply@getkenka.com
LOG_CHANNEL=single
LOG_LEVEL=info
EOF
fi

password=$(sed -n 's/^DB_PASSWORD=//p' "$root/shared/backend.env")
[[ "$password" =~ ^[0-9a-f]{64}$ ]]
runuser -u postgres -- psql -X -q -d postgres -v ON_ERROR_STOP=1 <<EOF
SELECT 'CREATE ROLE getkenka LOGIN' WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'getkenka') \gexec
ALTER ROLE getkenka PASSWORD '$password';
SELECT 'CREATE DATABASE getkenka OWNER getkenka' WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'getkenka') \gexec
ALTER DATABASE getkenka SET timezone TO 'UTC';
EOF

if [[ ! -e "$root/shared/frontend.env" ]]; then
    install -o sysuser -g www-data -m 0600 /dev/null "$root/shared/frontend.env"
    cat > "$root/shared/frontend.env" <<'EOF'
VITE_APP_NAME=GETKENKA
VITE_FRONTEND_URL=https://getkenka.com
VITE_API_URL_CLIENT=https://getkenka.com/api
VITE_API_URL_SERVER=http://127.0.0.1:18085
EOF
fi

install -m 0644 "$source_dir/getkenka-fpm.conf" /etc/php/8.3/fpm/pool.d/getkenka.conf
install -m 0644 "$source_dir/getkenka-frontend.service" /etc/systemd/system/getkenka-frontend.service
install -m 0440 /dev/null /etc/sudoers.d/getkenka-release
printf '%s\n' 'sysuser ALL=(root) NOPASSWD: /usr/bin/systemctl restart getkenka-frontend.service, /usr/bin/systemctl stop getkenka-frontend.service' > /etc/sudoers.d/getkenka-release
visudo -cf /etc/sudoers.d/getkenka-release >/dev/null
php-fpm8.3 -t
systemctl reload php8.3-fpm
chown sysuser:www-data /run/php/getkenka-fpm.sock
systemctl daemon-reload
systemctl enable getkenka-frontend.service

site=/etc/nginx/sites-available/getkenka.com.conf
enabled=/etc/nginx/sites-enabled/getkenka.com.conf
install -m 0644 "$source_dir/nginx-ubuntu.conf" "$site"
ln -sfn "$site" "$enabled"
if ! nginx -t; then
    rm -- "$enabled"
    exit 1
fi
systemctl reload nginx
