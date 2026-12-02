#!/bin/bash
# Run from the caddy-internal stack directory, with the container running.
set -euo pipefail
umask 077

route=conf/routes/local.caddy
assets=conf/local-dashboard
work=$(mktemp -d conf/.private-deploy.XXXXXXXX)
trap 'rm -f -- "$work/source" "$work/route" "$work/previous" "$work/index.html" "$work/app.js" "$work/old-index.html" "$work/old-app.js"; rmdir -- "$work"' EXIT
sops decrypt --input-type binary --output-type binary ../caddy/otc.caddy > "$work/source"
sed -n 's/^# local-internal: //p' "$work/source" > "$work/route"
if [ ! -s "$work/route" ]; then
  echo 'No internal routes found in the shared Caddy secret.' >&2
  exit 1
fi
for asset in index.html app.js; do
  sed -n "s/^# local-${asset/./\\.}: //p" "$work/source" | base64 -d > "$work/$asset"
  test -s "$work/$asset"
done
if cmp -s "$work/route" "$route" && cmp -s "$work/index.html" "$assets/index.html" &&
   cmp -s "$work/app.js" "$assets/app.js" && [ ! -e conf/routes/tibia.caddy ]; then exit 0; fi

# Save every previous output before publishing any replacement.
if [ -f "$route" ]; then cp -p -- "$route" "$work/previous"; fi
for asset in index.html app.js; do
  if [ -f "$assets/$asset" ]; then cp -p -- "$assets/$asset" "$work/old-$asset"; fi
done
# The container needs to read the route, but it is never tracked in Git.
chmod 644 "$work/route"
mkdir -p -m 755 "$assets"
for asset in index.html app.js; do
  chmod 644 "$work/$asset"
  mv -- "$work/$asset" "$assets/$asset"
done
legacy=conf/routes/tibia.caddy
if [ -f "$legacy" ]; then mv -- "$legacy" "$work/legacy"; fi
mv -- "$work/route" "$route"
restore_route() {
  if [ -f "$work/previous" ]; then
    mv -- "$work/previous" "$route"
  else
    rm -f -- "$route"
  fi
  for asset in index.html app.js; do
    if [ -f "$work/old-$asset" ]; then
      mv -- "$work/old-$asset" "$assets/$asset"
    else
      rm -f -- "$assets/$asset"
    fi
  done
  if [ -f "$work/legacy" ]; then mv -- "$work/legacy" "$legacy"; fi
}
if ! docker compose exec -T caddy caddy validate --adapter caddyfile --config /etc/caddy/Caddyfile > /dev/null 2>&1; then
  restore_route
  echo 'Internal Caddy rejected the private route; restored the previous config.' >&2
  exit 1
fi
# Internal Caddy has its admin API disabled.
if ! docker compose restart caddy; then
  restore_route
  docker compose restart caddy
  exit 1
fi
rm -f -- "$work/legacy"
