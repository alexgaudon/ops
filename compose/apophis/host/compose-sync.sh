#!/bin/bash
# Reconcile changed existing projects on Apophis. Installed outside the checkout.
set -euo pipefail
umask 077
source "$(dirname -- "${BASH_SOURCE[0]}")/deploy-fetch.sh"
cd "${APOPHIS_COMPOSE_ROOT:-/srv/compose}"
root=$PWD
ownership_dir=${APOPHIS_DOCO_CD_OWNERSHIP_DIR:-/etc/ops-deploy/doco-cd-owned}
gitdir=$(git rev-parse --absolute-git-dir)
exec 9>"$gitdir/apophis-compose.lock"
flock -n 9 || exit 0
deploy_fetch
target=$(git rev-parse FETCH_HEAD)
if [[ $(git symbolic-ref --quiet --short HEAD) != main ]] ||
   ! git diff --quiet HEAD -- || ! git merge-base --is-ancestor HEAD "$target"; then
  echo 'Refusing to sync a dirty, non-main, or divergent checkout' >&2
  exit 1
fi

# Capture the actual Compose mappings before Git advances the checkout.
live=$(docker ps -a --format '{{.Label "com.docker.compose.project"}}|{{.Label "com.docker.compose.project.working_dir"}}|{{.Label "com.docker.compose.project.config_files"}}')
paths=$(git ls-tree -r --name-only "$target" -- compose/apophis/)
stacks=()
failed=0
while IFS= read -r path; do
  [[ $path =~ ^compose/apophis/([a-z0-9][a-z0-9-]*)/compose\.yaml$ ]] || continue
  stack=${BASH_REMATCH[1]}
  [[ ! -e $ownership_dir/$stack ]] || continue
  dir=$root/compose/apophis/$stack
  grep -Fxq "$stack|$dir|$dir/compose.yaml" <<< "$live" || continue
  ref=refs/deploy/apophis/$stack
  if ! deployed=$(git rev-parse --verify -q "$ref") ||
     ! git merge-base --is-ancestor "$deployed" "$target"; then
    echo "$stack: missing or divergent deployed revision; verify the live baseline" >&2
    failed=1
    continue
  fi
  changed=("compose/apophis/$stack/")
  case $stack in
    caddy) changed+=(compose/apophis/host/caddy-reload.sh) ;;
    caddy-internal) changed+=(compose/apophis/host/caddy-internal-private.sh) ;;
    docker-discord-alerts) changed+=(tools/docker-event-alerts.py) ;;
  esac
  if ! git diff --quiet "$deployed" "$target" -- "${changed[@]}"; then
    if [[ $stack == preview-proxy ]]; then
      stacks=("$stack" "${stacks[@]}")
    else
      stacks+=("$stack")
    fi
  fi
done <<< "$paths"

((failed == 0)) || exit 1
((${#stacks[@]})) || exit 0
git merge --quiet --ff-only "$target"

deploy() (
  stack=$1
  cd "$root/compose/apophis/$stack" || return 1
  compose=(docker compose --project-directory "$PWD" -p "$stack" -f compose.yaml)
  if [[ $stack == dozzle-agent ]] && ! nft list table inet dozzle_agent >/dev/null; then
    echo "$stack: Dozzle agent port filter is not loaded" >&2
    return 1
  fi
  # The Caddy reload changes directory before the EXIT trap runs.
  work=$(mktemp -d "$PWD/.sync.XXXXXXXX") || return 1
  trap 'rm -f -- "$work/env" "$work/ca"; rmdir -- "$work"' EXIT
  candidate=("${compose[@]}")
  if [[ -f secrets.env ]]; then
    sops decrypt secrets.env > "$work/env" || return 1
    candidate+=(--env-file "$work/env")
  fi
  "${candidate[@]}" config --quiet || return 1
  "${candidate[@]}" pull --quiet --ignore-buildable || return 1
  if [[ $stack == caddy-internal && -f conf/trust/proxmox-cluster-ca.pem.sops ]]; then
    sops decrypt --input-type binary --output-type binary conf/trust/proxmox-cluster-ca.pem.sops > "$work/ca" || return 1
    openssl x509 -in "$work/ca" -noout && chmod 644 "$work/ca" &&
      mv -- "$work/ca" conf/trust/proxmox-cluster-ca.pem || return 1
  fi
  if [[ -f $work/env ]]; then
    mv -- "$work/env" .env || return 1
  fi
  "${compose[@]}" up -d --build --force-recreate --wait --wait-timeout 120 || return 1
  case $stack in
    caddy) cd "$root" && bash compose/apophis/host/caddy-reload.sh ;;
    caddy-internal) bash ../host/caddy-internal-private.sh ;;
  esac
)

# Preview proxy provides a network used by both Caddy projects.
preview_failed=0
for stack in "${stacks[@]}"; do
  if [[ $preview_failed == 1 && $stack == caddy* && $stack != caddy-traffic ]]; then
    echo "$stack: waiting for preview-proxy" >&2
    continue
  fi
  ref=refs/deploy/apophis/$stack
  deployed=$(git rev-parse "$ref")
  if deploy "$stack" && git update-ref "$ref" "$target" "$deployed"; then
    echo "$stack: deployed $(git rev-parse --short "$target")"
    if [[ -n ${OPS_DEPLOY_EVENTS:-} ]]; then printf 'deployed %s %.12s\n' "$stack" "$target" >> "$OPS_DEPLOY_EVENTS"; fi
  else
    echo "$stack: deploy failed; will retry" >&2
    if [[ -n ${OPS_DEPLOY_EVENTS:-} ]]; then printf 'failed %s %.12s\n' "$stack" "$target" >> "$OPS_DEPLOY_EVENTS"; fi
    failed=1
    [[ $stack != preview-proxy ]] || preview_failed=1
  fi
done
exit "$failed"
