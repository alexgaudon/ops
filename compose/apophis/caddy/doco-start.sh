#!/bin/sh
set -eu
umask 077
cp -R /caddy-source/. /etc/caddy/
mkdir -p /etc/caddy/private
# The internal routes and dashboard are tagged comments in the shared input.
sed '/^# local-/d' /doco-input/otc.caddy > /etc/caddy/private/routes.caddy
cat /doco-input/private.caddy >> /etc/caddy/private/routes.caddy
if ! caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile >/dev/null 2>&1; then
    echo 'Public Caddy rejected the release config.' >&2
    exit 1
fi
exec caddy run --config /etc/caddy/Caddyfile --adapter caddyfile
