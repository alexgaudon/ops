#!/bin/sh
set -eu
cd /mnt/pool/ops/compose/agnes/dozzle-jellyfin
/usr/sbin/nft -f data/dozzle-hub.nft
# Preserve the deployed configuration. Only Doco-CD may create the hub.
container=$(docker ps -aq \
    --filter label=com.docker.compose.project=dozzle-jellyfin \
    --filter label=com.docker.compose.service=dozzle \
    --filter label=com.docker.compose.oneoff=False)
case "$container" in
    ''|*'
'*)
        echo 'Expected one Dozzle hub container. Check the Agnes Doco-CD deployment.' >&2
        exit 1
        ;;
esac
docker start "$container" >/dev/null
