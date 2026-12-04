#!/bin/bash
# Send one Discord alert per incident. Never log the webhook or response body.
set -euo pipefail
umask 077
[[ $# == 4 ]] || exit 2
host=$1 result=$2 secret=$3 state=$4
case $host in
  Apophis) logs='journalctl -u ops-compose-sync.service' ;;
  Agnes) logs='/mnt/pool/ops-tools/compose-sync/last-run.log' ;;
  *) exit 2 ;;
esac
install -d -m 700 "$state"
exec 9>"$state/notify.lock"
flock 9
case $result in
  success) rm -f -- "$state/notified"; exit 0 ;;
  failed|test) ;;
  *) exit 2 ;;
esac
[[ $result == test || ! -e $state/notified ]] || exit 0
if [[ ! -r $secret ]]; then
  echo 'Deploy alert: webhook not configured' >&2
  exit 1
fi
webhook=$(<"$secret")
if [[ ! $webhook =~ ^https://discord\.com/api/webhooks/[0-9]+/[a-zA-Z0-9_-]+$ ]]; then
  echo 'Deploy alert: missing or invalid Discord webhook' >&2
  exit 1
fi
if [[ $result == test ]]; then
  message="Test: $host can send deployment alerts. No deployment failed."
else
  message="**$host automatic deploy failed.** Check \`$logs\` on $host. Pending changes will retry."
fi
if ! printf 'url = "%s"\n' "$webhook" | curl --disable --config - --silent --fail \
  --max-time 10 --proto '=https' --output /dev/null --header 'Content-Type: application/json' \
  --data-binary "{\"content\":\"$message\",\"allowed_mentions\":{\"parse\":[]}}"; then
  echo 'Deploy alert: Discord delivery failed; will retry on next deploy failure' >&2
  exit 1
fi
if [[ $result == failed ]]; then : > "$state/notified"; fi
