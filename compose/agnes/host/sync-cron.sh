#!/bin/bash
# Run from a root TrueNAS Cron Job; state and logs live on the data pool.
set -euo pipefail
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
umask 077
root=${AGNES_OPS_ROOT:-/mnt/pool/ops}
state=${AGNES_SYNC_STATE:-/mnt/pool/ops-tools/compose-sync}
failures=$state/failures
install -d -m 700 "$state"
exec 8>"$state/cron.lock"
flock -n 8 || exit 0
log=$(mktemp "$state/log.XXXXXXXX")
status=$(mktemp "$state/status.XXXXXXXX")
OPS_DEPLOY_EVENTS=$(mktemp "$state/events.XXXXXXXX")
export OPS_DEPLOY_EVENTS
trap 'rm -f -- "$log" "$status" "$OPS_DEPLOY_EVENTS"' EXIT
result=0
timeout 30m bash "$root/compose/agnes/host/compose-update.sh" --sync >"$log" 2>&1 || result=$?
# A scheduled run that overlaps maintenance did not attempt a deploy.
if ((result == 75)); then exit 0; fi
mv -f -- "$log" "$state/last-run.log"
if ((result)); then
  archive="$failures/failure-$(date -u +%Y%m%dT%H%M%SZ)-exit-$result-${log##*.}.log"
  if ! (install -d -m 700 "$failures" && cp -- "$state/last-run.log" "$archive") >>"$state/last-run.log" 2>&1; then
    echo 'Could not archive failed deploy log' >>"$state/last-run.log"
  fi
fi
if [[ -d $failures ]]; then
  find "$failures" -maxdepth 1 -type f -name 'failure-*-exit-*.log' \
    -mmin +20159 -delete >>"$state/last-run.log" 2>&1 || true # 14 days
fi
host_webhook=${AGNES_DEPLOY_HOST_WEBHOOK:-/mnt/pool/ops-tools/docker-discord-alerts/webhook}
notify_deploy() {
  local route=
  if [[ -s $host_webhook ]]; then route=$host_webhook; fi
  bash "$root/tools/deploy-notify.sh" Agnes "$1" "$state/webhook" "$state/notify" \
    "$OPS_DEPLOY_EVENTS" "$route" >>"$state/last-run.log" 2>&1 || true
}
# Keep an unreachable remote separate from ordinary deployment incidents.
if ((result == 69)); then
  if [[ -s $host_webhook ]]; then notify_deploy unreachable; fi
  exit 0
fi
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
notify_deploy "$notify"
exit "$result"
