#!/bin/bash
# The same installed script runs on the coordinator and behind Agnes's forced SSH command.
set -euo pipefail
umask 077
export GIT_TERMINAL_PROMPT=0

die() { echo "$*" >&2; exit 1; }
hub_base=compose/agnes/dozzle-jellyfin/compose.yaml
hub_overlay=compose/agnes/dozzle-jellyfin/compose.multihost.yaml
agent_file=compose/apophis/dozzle-agent/compose.agent.yaml
image_re='^amir20/dozzle:v[0-9]+\.[0-9]+\.[0-9]+$'
ref=refs/deploy/dozzle/pair

image_from() {
  local image
  image=$(awk '$1 == "image:" { print $2 }' "$1")
  [[ $image =~ $image_re ]] || die 'Expected one versioned Dozzle image'
  printf '%s\n' "$image"
}

open_checkout() {
  cd "$1"
  exec 9>"$(git rev-parse --absolute-git-dir)/$2"
  flock -w 20 9 || die 'Could not acquire the deployment lock'
  [[ $(git branch --show-current) == main && -z $(git status --porcelain --untracked-files=no) ]] ||
    die 'Expected a clean main checkout'
  # Use a private fetch ref: unrelated Git fetches need not share FETCH_HEAD.
  git fetch --quiet --no-write-fetch-head origin main:refs/dozzle/candidate
  target=$(git rev-parse refs/dozzle/candidate)
  work=$(mktemp -d)
  trap 'rm -f -- "$work/hub" "$work/agent"; rmdir -- "$work"' EXIT
  git show "$target:$hub_overlay" > "$work/hub"
  git show "$target:$agent_file" > "$work/agent"
  image=$(image_from "$work/hub")
  [[ $(image_from "$work/agent") == "$image" ]] || die 'Dozzle hub and agent versions differ in Git'
}

check_install() {
  local live=$1 candidate=$2 old
  [[ -f $live && ! -L $live ]] || die 'Missing installed Dozzle manifest'
  old=$(image_from "$live")
  cmp -s "$candidate" <(awk -v old="$old" -v new="$image" '$0 == "    image: " old {$0="    image: " new} {print}' "$live") ||
    die 'Installed Dozzle manifest has non-image differences; manual review required'
  [[ $(docker inspect --format '{{.State.Running}}' "$container") == true ]] ||
    die 'Dozzle container is not running'
  "${compose[@]}" config --quiet
}

deploy() {
  local live=$1 candidate=$2 tmp
  if ! cmp -s "$live" "$candidate"; then
    tmp=$(mktemp "${live}.dozzle-sync.XXXXXXXX")
    if ! { cp --preserve=mode,ownership "$live" "$tmp" && cat "$candidate" > "$tmp" && mv -- "$tmp" "$live"; }; then
      rm -f -- "$tmp"
      die 'Could not publish the installed Dozzle manifest'
    fi
  fi
  if [[ $(docker inspect --format '{{.Config.Image}}' "$container") != "$image" ]]; then
    "${compose[@]}" up -d --no-deps --no-build --pull never --wait --wait-timeout 60 "$service"
  fi
  [[ $(docker inspect --format '{{.Config.Image}} {{.State.Running}}' "$container") == "$image true" ]] ||
    die 'Dozzle did not start with the expected image'
}

if [[ ${1-} == hub-ssh && $# == 1 ]]; then
  # Do not eval SSH_ORIGINAL_COMMAND or let it select a path, image, or shell.
  [[ ${SSH_ORIGINAL_COMMAND:-} =~ ^(check|stage|apply)\ ([a-f0-9]{40})$ ]] || die 'Unsupported Dozzle request'
  action=${BASH_REMATCH[1]}
  expected=${BASH_REMATCH[2]}
  open_checkout /mnt/pool/ops agnes-compose-update.lock
  [[ $target == "$expected" ]] || die 'Main advanced; retry on the next sync'
  git diff --quiet HEAD "$target" -- "$hub_base" || die 'Hub base Compose file differs from Git'
  cd compose/agnes/dozzle-jellyfin
  container=dozzle-jellyfin-dozzle-1 service=dozzle
  compose=(docker compose -p dozzle-jellyfin -f compose.yaml -f data/compose.multihost.yaml)
  check_install data/compose.multihost.yaml "$work/hub"
  if [[ $action == check ]]; then
    [[ $(docker inspect --format '{{.Config.Image}}' "$container") == "$image" ]] || die 'Hub image differs from Git'
  elif [[ $action == stage ]]; then
    docker pull --quiet "$image"
  else
    deploy data/compose.multihost.yaml "$work/hub"
  fi
  if [[ $action != stage ]]; then
    for ((attempt=0; attempt<15; attempt++)); do
      # Dozzle reports one local and one remote Docker client on startup.
      if docker exec "$container" /dozzle healthcheck >/dev/null 2>&1 &&
         docker logs --tail 250 "$container" 2>&1 | grep -E '"clients":2[,}]' >/dev/null; then exit 0; fi
      sleep 2
    done
    die 'Hub health or connection to the agent could not be verified'
  fi
  exit 0
fi

[[ $# == 0 || ( $# == 1 && $1 == --check ) ]] || die 'Usage: dozzle-sync [--check]'
open_checkout /srv/compose apophis-compose.lock
deployed=$(git rev-parse --verify "$ref")
git merge-base --is-ancestor "$deployed" "$target" || die 'Dozzle deployment ref diverged from main'
if [[ $# == 0 ]] && git diff --quiet "$deployed" "$target" -- "$hub_base" "$hub_overlay" "$agent_file"; then exit 0; fi
git diff --quiet "$deployed" "$target" -- "$hub_base" || die 'Hub base Compose change requires manual deployment'
remote=(ssh -F /dev/null -T -o BatchMode=yes -o IdentitiesOnly=yes -o StrictHostKeyChecking=yes
        -o UserKnownHostsFile=/etc/ops-deploy/dozzle-known-hosts -o ConnectTimeout=5
        -i /etc/ops-deploy/dozzle-hub-key root@10.0.0.5)
container=dozzle-agent-agent-1 service=agent
cd /opt/dozzle-agent
compose=(docker compose -p dozzle-agent -f compose.agent.yaml)
systemctl is-active --quiet dozzle-agent-filter.service || die 'Dozzle agent port filter is not active'
check_install compose.agent.yaml "$work/agent"
if [[ ${1-} == --check ]]; then
  [[ $(docker inspect --format '{{.Config.Image}}' "$container") == "$image" ]] || die 'Agent image differs from Git'
  "${remote[@]}" "check $target"
  echo "Verified Dozzle hub and agent on ${image#*:}"
  exit 0
fi
if [[ -n ${OPS_DEPLOY_EVENTS:-} ]]; then
  # If a stage, deploy, or post-deploy check fails, leave a failed stack row.
  trap 'rc=$?; if ((rc)); then printf "failed dozzle %.12s\n" "$target" >> "$OPS_DEPLOY_EVENTS"; fi; rm -f -- "$work/hub" "$work/agent"; rmdir -- "$work"' EXIT
fi
docker pull --quiet "$image"
"${remote[@]}" "stage $target"
deploy compose.agent.yaml "$work/agent"
"${remote[@]}" "apply $target"
git update-ref "$ref" "$target" "$deployed"
if [[ -n ${OPS_DEPLOY_EVENTS:-} ]]; then printf 'deployed dozzle %.12s\n' "$target" >> "$OPS_DEPLOY_EVENTS"; fi
echo "Dozzle hub and agent deployed ${target:0:12} (${image#*:})"
