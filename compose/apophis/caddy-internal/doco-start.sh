#!/bin/sh
set -eu
umask 077
cp -R /caddy-source/. /etc/caddy/
mv /etc/caddy/trust/proxmox-cluster-ca.pem.sops /etc/caddy/trust/proxmox-cluster-ca.pem
mkdir -p /etc/caddy/local-dashboard
sed -n 's/^# local-internal: //p' /doco-input/otc.caddy > /etc/caddy/routes/local.caddy
test -s /etc/caddy/routes/local.caddy
for asset in index.html app.js; do
    pattern=$(printf '%s\n' "$asset" | sed 's/\./\\./g')
    sed -n "s/^# local-$pattern: //p" /doco-input/otc.caddy | base64 -d > "/etc/caddy/local-dashboard/$asset"
    test -s "/etc/caddy/local-dashboard/$asset"
done
if ! caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile >/dev/null 2>&1; then
    echo 'Internal Caddy rejected the release config.' >&2
    exit 1
fi
exec caddy run --config /etc/caddy/Caddyfile --adapter caddyfile
