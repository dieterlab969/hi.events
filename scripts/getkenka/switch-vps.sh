#!/usr/bin/env bash
set -euo pipefail

source_dir=$(cd -- "$(dirname -- "$0")" && pwd)
site=/etc/nginx/sites-available/getkenka.com.conf
backup="$site.before-getkenka-$(date -u +%Y%m%dT%H%M%SZ)"

health_response='import json, sys; sys.exit(not ((result := sys.stdin.read()).startswith("{") and json.loads(result).get("status") == "ok"))'
curl --noproxy '*' -fsS --max-time 8 -H 'Host: getkenka.com' http://10.0.0.2/api/up | python3 -c "$health_response"
curl --noproxy '*' -fsS --max-time 8 -H 'Host: getkenka.com' http://10.0.0.2/auth/login -o /dev/null
cp -p -- "$site" "$backup"
install -m 0644 "$source_dir/nginx-vps.conf" "$site"

wait_for_https() {
    for _ in {1..8}; do
        if curl --noproxy '*' -fsS --max-time 5 --resolve getkenka.com:443:127.0.0.1 https://getkenka.com/api/up | python3 -c "$health_response"; then
            return 0
        fi
        sleep 2
    done
    return 1
}

if nginx -t && systemctl reload nginx && wait_for_https; then
    printf 'VPS rollback configuration: %s\n' "$backup"
else
    echo 'VPS cutover failed. Restoring the previous Nginx configuration.' >&2
    grep -F 'server: getkenka.com, request: "GET /api/up ' /var/log/nginx/error.log | tail -5 >&2 || true
    cp -p -- "$backup" "$site"
    nginx -t && systemctl reload nginx
    exit 1
fi
