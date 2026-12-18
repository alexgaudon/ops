#!/bin/bash
# Summarize deploys in Discord. Never log the webhook or response body.
set -euo pipefail
umask 077
[[ $# -ge 4 && $# -le 5 ]] || exit 2
host=$1 result=$2 secret=$3 state=$4 events=${5:-/dev/null}
case $host in
  Apophis) logs='journalctl -u ops-compose-sync.service' ;;
  Agnes) logs='/mnt/pool/ops-tools/compose-sync/last-run.log' ;;
  *) exit 2 ;;
esac
# Only the scheduled fetch uses exit 69. Don't clear or open a Discord incident.
if [[ $result == systemd && ${SERVICE_RESULT:-} == exit-code &&
      ${EXIT_CODE:-} == exited && ${EXIT_STATUS:-} == 69 ]]; then
  exit 0
fi
install -d -m 700 "$state"
exec 9>"$state/notify.lock"
flock 9
if [[ $result == systemd ]]; then
  result=failed
  if [[ ${SERVICE_RESULT:-} == success ]]; then result=success; fi
fi
rows=
if [[ -f $events ]]; then
  while IFS=' ' read -r outcome stack revision extra; do
    case $outcome in
      deployed) icon=✅ ;;
      failed) icon=❌ ;;
      *) continue ;;
    esac
    [[ $stack =~ ^[a-z0-9-]{1,40}$ && $revision =~ ^[0-9a-f]{7,12}$ && -z $extra ]] || continue
    rows+="\\n- $icon \`$stack\`: $outcome (\`$revision\`)"
  done < "$events"
fi
case $result in
  success) rm -f -- "$state/notified"; [[ -n $rows ]] || exit 0 ;;
  failed|test) ;;
  *) exit 2 ;;
esac
[[ $result != failed || -n $rows || ! -e $state/notified ]] || exit 0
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
  message="**$host deploy summary (test)**$rows\\nNo stack was changed."
elif [[ -n $rows ]]; then
  message="**$host deploy summary**$rows"
  if [[ $result == failed ]]; then message+="\\n❌ Run failed; check \`$logs\`."; fi
else
  message="❌ **$host automatic deploy failed.** Check \`$logs\` on $host. Pending changes will retry."
fi
if ! printf 'url = "%s"\n' "$webhook" | curl --disable --config - --silent --fail \
  --max-time 10 --proto '=https' --output /dev/null --header 'Content-Type: application/json' \
  --data-binary "{\"content\":\"$message\",\"allowed_mentions\":{\"parse\":[]}}"; then
  echo 'Deploy alert: Discord delivery failed; will retry on next deploy failure' >&2
  exit 1
fi
if [[ $result == failed && -z $rows ]]; then : > "$state/notified"; fi
