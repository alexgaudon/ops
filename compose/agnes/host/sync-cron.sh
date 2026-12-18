#!/bin/bash
# Run from a root TrueNAS Cron Job; state and logs live on the data pool.
set -euo pipefail
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
umask 077
state=/mnt/pool/ops-tools/compose-sync
install -d -m 700 "$state"
exec 8>"$state/cron.lock"
flock -n 8 || exit 0
log=$(mktemp "$state/log.XXXXXXXX")
status=$(mktemp "$state/status.XXXXXXXX")
OPS_DEPLOY_EVENTS=$(mktemp "$state/events.XXXXXXXX")
export OPS_DEPLOY_EVENTS
trap 'rm -f -- "$log" "$status" "$OPS_DEPLOY_EVENTS"' EXIT
result=0
timeout 30m bash /mnt/pool/ops/compose/agnes/host/compose-update.sh --sync >"$log" 2>&1 || result=$?
# A scheduled run that overlaps maintenance did not attempt a deploy.
if ((result == 75)); then exit 0; fi
mv -f -- "$log" "$state/last-run.log"
# Unreachable Git remote: keep the log and leave any active incident intact.
if ((result == 69)); then exit 0; fi
if ((result)); then
  # Preserve the incident ID across consecutive retries.
  incident=$(awk '$1 == "failed" {print $2}' "$state/status" 2>/dev/null || true)
  printf 'failed %s\n' "${incident:-$(date +%s)}" > "$status"
else
  printf 'ok\n' > "$status"
fi
mv -f -- "$status" "$state/status"
notify=success
if ((result)); then notify=failed; fi
bash /mnt/pool/ops/tools/deploy-notify.sh Agnes "$notify" \
  /mnt/pool/ops-tools/compose-sync/webhook "$state/notify" "$OPS_DEPLOY_EVENTS" >>"$state/last-run.log" 2>&1 || true
exit "$result"
