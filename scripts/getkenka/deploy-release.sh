#!/usr/bin/env bash
set -euo pipefail
umask 027

root=$(cd -- "$(dirname -- "$0")/.." && pwd)
export PATH="$root/node/bin:$PATH"
command=${1:-}
revision=${2:-}

case "$command" in
    deploy|bootstrap)
        [[ "$revision" =~ ^[0-9a-f]{40}$ ]] || exit 2
        ;;
    rollback)
        [[ $# -eq 1 ]] || exit 2
        ;;
    *)
        echo 'Usage: deploy-release.sh {deploy SHA|bootstrap SHA|rollback}' >&2
        exit 2
        ;;
esac

exec 9> "$root/deploy.lock"
flock -x 9

prior=$(readlink "$root/current" || true)
stage=
switched=false
log=$(mktemp "$root/shared/deploy.XXXXXXXX.log")
chmod 600 "$log"

set_release_link() {
    local link=$1 release=$2
    ln -sfn "$release" "$root/$link.next"
    mv -Tf "$root/$link.next" "$root/$link"
}

activate() {
    set_release_link current "$1" && {
        sudo -n /usr/bin/systemctl restart getkenka-frontend.service
    } >> "$log" 2>&1
}

healthy() {
    local url=$1
    curl -fsS --max-time 5 -H 'Host: getkenka.com' "$url/auth/login" -o /dev/null 2>> "$log" &&
    curl -fsS --max-time 5 -H 'Host: getkenka.com' "$url/api/public/sitemap.xml" -o /dev/null 2>> "$log" &&
    curl -fsS --max-time 5 -H 'Host: getkenka.com' "$url/api/up" 2>> "$log" | jq -e '.status == "ok"' > /dev/null 2>> "$log"
}

wait_for_health() {
    local url=$1
    for _ in {1..8}; do
        if healthy "$url"; then
            return 0
        fi
        sleep 2
    done
    return 1
}

finish() {
    local status=$?
    if (( status != 0 )); then
        if [[ "$switched" == true ]]; then
            if [[ -n "$prior" ]]; then
                if activate "$prior" && wait_for_health http://127.0.0.1:18084; then
                    echo 'Deployment failed. The previous release is active.' >&2
                else
                    echo 'Deployment failed and rollback did not pass its health check.' >&2
                fi
            else
                rm -f -- "$root/current"
                { sudo -n /usr/bin/systemctl stop getkenka-frontend.service; } >> "$log" 2>&1 || true
            fi
        fi
        echo "See the private server log: $log" >&2
    fi
    if [[ -n "$stage" ]]; then
        rm -rf -- "$stage"
    fi
    exit "$status"
}

trap finish EXIT
trap 'exit 1' HUP INT TERM

if [[ "$command" == rollback ]]; then
    release=$(readlink "$root/previous")
    [[ -d "$release" ]] || exit 1
else
    if [[ "$command" == deploy && -z "$prior" ]]; then
        echo 'Bootstrap the first Ubuntu release before enabling automatic deployment.' >&2
        exit 1
    fi

    release="$root/releases/$revision"
    stage=$(mktemp -d "$root/releases/.incoming.XXXXXXXX")
    cat > "$stage/release.tar.gz"
    if [[ ! -d "$release" ]]; then
        mkdir "$stage/app"
        tar -xzf "$stage/release.tar.gz" --no-same-owner --no-same-permissions -C "$stage/app"
        test -s "$stage/app/frontend/dist/client/index.html"
        test -s "$stage/app/frontend/dist/server/entry.server.js"
        (
            cd "$stage/app/backend"
            ln -s "$root/shared/backend.env" .env
            cp -an storage/. "$root/shared/storage/"
            rm -rf storage
            ln -s "$root/shared/storage" storage
            ln -s "$root/shared/storage/app/public" public/storage
            php8.3 /usr/bin/composer install --no-dev --prefer-dist --no-progress --no-interaction --optimize-autoloader
        ) >> "$log" 2>&1
        (
            cd "$stage/app/frontend"
            ln -s "$root/shared/frontend.env" .env
            npm exec --yes --package=yarn@1.22.22 -- yarn install --frozen-lockfile --non-interactive
        ) >> "$log" 2>&1
        mv -T "$stage/app" "$release"
    fi
    (cd "$release/backend" && php8.3 artisan migrate --force --no-interaction) >> "$log" 2>&1
fi

switched=true
activate "$release"
wait_for_health http://127.0.0.1:18084
if [[ "$command" != bootstrap ]]; then
    wait_for_health https://getkenka.com
fi
if [[ -n "$prior" && "$prior" != "$release" ]]; then
    set_release_link previous "$prior"
fi
printf 'Healthy release: %s\n' "$(basename -- "$release")"
