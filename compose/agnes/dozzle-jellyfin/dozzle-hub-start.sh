#!/bin/sh
set -eu
cd /mnt/pool/ops/compose/agnes/dozzle-jellyfin
/usr/sbin/nft -f data/dozzle-hub.nft
# Doco-CD owns this project after migration. Restart its existing container so
# a reboot keeps the deployed configuration instead of recreating it from the
# legacy shared checkout.
container=$(docker ps -aq \
    --filter label=com.docker.compose.project=dozzle-jellyfin \
    --filter label=com.docker.compose.service=dozzle)
if [ -n "$container" ]; then
    docker start "$container" >/dev/null
else
    docker compose -f compose.yaml up -d --pull never --wait --wait-timeout 60
fi
