#!/bin/bash
# Summarize deploys in Discord. Never log the webhook or response body.
set -euo pipefail
umask 077
[[ $# -ge 4 && $# -le 6 ]] || exit 2
host=$1 result=$2 secret=$3 state=$4 events=${5:-/dev/null}
host_secret=${6:-}
case $host in
  Apophis) logs='journalctl -u ops-compose-sync.service' ;;
  Agnes) logs='/mnt/pool/ops-tools/compose-sync/failures/' ;;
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
deployed_rows=
failed_rows=
if [[ -f $events ]]; then
  while IFS=' ' read -r outcome stack revision extra; do
    case $outcome in
      deployed) icon=✅ ;;
      failed) icon=❌ ;;
      *) continue ;;
    esac
    [[ $stack =~ ^[a-z0-9-]{1,40}$ && $revision =~ ^[0-9a-f]{7,12}$ && -z $extra ]] || continue
    row="\\n- $icon \`$stack\`: $outcome (\`$revision\`)"
    rows+="$row"
    if [[ $outcome == deployed ]]; then deployed_rows+="$row"; else failed_rows+="$row"; fi
  done < "$events"
fi
send_discord() {
  local webhook
  if [[ ! -r $1 ]]; then
    echo 'Deploy alert: webhook not configured' >&2
    return 1
  fi
  webhook=$(<"$1")
  if [[ ! $webhook =~ ^https://discord\.com/api/webhooks/[0-9]+/[a-zA-Z0-9_-]+$ ]]; then
    echo 'Deploy alert: missing or invalid Discord webhook' >&2
    return 1
  fi
  if ! printf 'url = "%s"\n' "$webhook" | curl --disable --config - --silent --fail \
    --max-time 10 --proto '=https' --output /dev/null --header 'Content-Type: application/json' \
    --data-binary "{\"content\":\"$2\",\"allowed_mentions\":{\"parse\":[]}}"; then
    echo 'Deploy alert: Discord delivery failed' >&2
    return 1
  fi
}
if [[ -n $host_secret ]]; then
  rc=0
  if [[ -n $deployed_rows ]]; then
    send_discord "$secret" "**$host deployed**$deployed_rows" || rc=1
  fi
  case $result in
    success)
      if [[ -e $state/notified || -e $state/poll-notified ]]; then
        if send_discord "$host_secret" "✅ **$host deploy checks recovered.**"; then
          rm -f -- "$state/notified" "$state/poll-notified"
        else rc=1; fi
      fi
      rm -f -- "$state/poll-streak"
      ;;
    failed)
      rm -f -- "$state/poll-streak"
      if [[ -n $failed_rows || ! -e $state/notified ]]; then
        if send_discord "$host_secret" "❌ **$host deploy failed.**$failed_rows\\nSee \`$logs\` on $host."; then
          : > "$state/notified"
        else rc=1; fi
      fi
      ;;
    unreachable)
      streak=0
      if [[ -s $state/poll-streak ]]; then read -r streak < "$state/poll-streak"; fi
      if [[ ! $streak =~ ^[0-3]$ ]]; then streak=0; fi
      if ((streak < 3)); then ((streak += 1)); fi
      printf '%d\n' "$streak" > "$state/poll-streak"
      if ((streak == 3)) && [[ ! -e $state/poll-notified ]]; then
        if send_discord "$host_secret" "❌ **$host Git polling failed three times.** See \`$logs\` on $host."; then
          : > "$state/poll-notified"
        else rc=1; fi
      fi
      ;;
    *) exit 2 ;;
  esac
  exit "$rc"
fi
case $result in
  success) rm -f -- "$state/notified"; [[ -n $rows ]] || exit 0 ;;
  failed|test) ;;
  *) exit 2 ;;
esac
[[ $result != failed || -n $rows || ! -e $state/notified ]] || exit 0
if [[ $result == test ]]; then
  message="**$host deploy summary (test)**$rows\\nNo stack was changed."
elif [[ -n $rows ]]; then
  message="**$host deploy summary**$rows"
  if [[ $result == failed ]]; then message+="\\n❌ Run failed; check \`$logs\`."; fi
else
  message="❌ **$host automatic deploy failed.** Check \`$logs\` on $host. Pending changes will retry."
fi
send_discord "$secret" "$message" || exit 1
if [[ $result == failed && -z $rows ]]; then : > "$state/notified"; fi
