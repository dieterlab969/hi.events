#!/usr/bin/env bash
set -euo pipefail

source_dir=$(cd -- "$(dirname -- "$0")" && pwd)
site=/etc/nginx/sites-available/getkenka.com.conf
backup="$site.before-getkenka-$(date -u +%Y%m%dT%H%M%SZ)"

health_response='import json, sys; sys.exit(json.load(sys.stdin).get("status") != "ok")'
curl -fsS --max-time 8 -H 'Host: getkenka.com' http://10.0.0.2:18084/api/up | python3 -c "$health_response"
curl -fsS --max-time 8 -H 'Host: getkenka.com' http://10.0.0.2:18084/auth/login -o /dev/null
cp -p -- "$site" "$backup"
install -m 0644 "$source_dir/nginx-vps.conf" "$site"

if nginx -t && systemctl reload nginx &&
    curl -fsS --retry 3 --retry-connrefused --max-time 8 --resolve getkenka.com:443:127.0.0.1 https://getkenka.com/api/up | python3 -c "$health_response"; then
    printf 'VPS rollback configuration: %s\n' "$backup"
else
    cp -p -- "$backup" "$site"
    nginx -t && systemctl reload nginx
    exit 1
fi
