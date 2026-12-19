#!/usr/bin/env bash
# Check by default. --apply is an explicit, potentially disruptive operation.
set -euo pipefail
umask 077

repo=${AGNES_OPS_ROOT:-/mnt/pool/ops}
sops=${AGNES_SOPS_BIN:-/mnt/pool/ops-tools/bin/sops}
export SOPS_AGE_KEY_FILE=${SOPS_AGE_KEY_FILE:-/mnt/pool/ops-tools/sops/age/keys.txt}
ownership_dir=${AGNES_DOCO_CD_OWNERSHIP_DIR:-/mnt/pool/ops-tools/compose-sync/doco-cd-owned}
doco_owns() { [[ -e $ownership_dir/$1 ]]; }
mode=check
case ${1-} in
  --check) shift ;;
  --apply) mode=apply; shift ;;
  --sync) mode=sync; shift; [[ $# == 0 ]] || exit 2 ;;
  --help) echo 'Usage: compose-update [--check|--apply] [stack] | compose-update --sync'; exit 0 ;;
  --*) echo 'Unknown option' >&2; exit 2 ;;
esac
[[ $# -le 1 ]] || { echo 'Specify at most one stack' >&2; exit 2; }

# Deliberately exclude TrueNAS apps and Dockge projects.
managed=(docker-discord-alerts downloader dozzle-jellyfin jellyfin-prod nas-media paperless syncthing windows2)
stacks=("${managed[@]}")
if [[ $# = 1 ]]; then
  found=false
  for stack in "${managed[@]}"; do
    [[ $1 != "$stack" ]] || found=true
  done
  "$found" || { echo 'Unknown or unmanaged stack' >&2; exit 2; }
  if doco_owns "$1"; then
    echo "$1: managed by Doco-CD; use Doco-CD instead" >&2
    exit 1
  fi
  stacks=("$1")
else
  selected=()
  for stack in "${stacks[@]}"; do
    doco_owns "$stack" || selected+=("$stack")
  done
  stacks=("${selected[@]}")
fi
if ((${#stacks[@]} == 0)); then
  echo 'No legacy-managed stacks selected'
  exit 0
fi

cd "$repo"
[[ $(git rev-parse --show-toplevel) = "$PWD" ]] || {
  echo 'The deployment directory must be the Git checkout root' >&2; exit 1;
}
[[ $(git branch --show-current) = main ]] || { echo 'Expected branch main' >&2; exit 1; }
gitdir=$(git rev-parse --absolute-git-dir)
exec 9>"$gitdir/agnes-compose-update.lock"
flock -n -E 75 9 || {
  result=$?
  if [[ $mode == sync && $result == 75 ]]; then exit 75; fi
  echo 'Could not acquire deployment lock' >&2
  exit 1
}
[[ -z $(git status --porcelain --untracked-files=no) ]] || {
  echo 'Tracked files have local changes; refusing to continue' >&2; exit 1;
}

if [[ $mode = apply ]]; then
  git pull --ff-only origin main
fi
if [[ $mode = sync ]]; then
  source "$repo/tools/deploy-fetch.sh"
  deploy_fetch
  target=$(git rev-parse FETCH_HEAD)
  git merge-base --is-ancestor HEAD "$target" || {
    echo 'Refusing to sync a divergent checkout' >&2; exit 1;
  }
  stacks=()
  pending=()
  for stack in "${managed[@]}"; do
    if doco_owns "$stack"; then continue; fi
    ref=refs/deploy/agnes/$stack
    deployed=$(git rev-parse --verify -q "$ref") || continue
    git merge-base --is-ancestor "$deployed" "$target" || {
      echo "$stack: deployed ref diverged from main" >&2; exit 1;
    }
    paths=("compose/agnes/$stack/")
    [[ $stack != docker-discord-alerts ]] || paths+=(tools/docker-event-alerts.py)
    if ! git diff --quiet "$deployed" "$target" -- "${paths[@]}"; then
      stacks+=("$stack")
      pending+=("$deployed")
    fi
  done
  ((${#stacks[@]})) || exit 0
  # Other stacks can have live bind mounts into the shared checkout.
  excludes=(':(exclude)compose/agnes/host/')
  for stack in "${stacks[@]}"; do excludes+=(":(exclude)compose/agnes/$stack/"); done
  if ! git diff --quiet HEAD "$target" -- compose/agnes/ "${excludes[@]}"; then
    echo 'Unenrolled Agnes files also changed; review before advancing the shared checkout' >&2
    exit 1
  fi
  git merge --quiet --ff-only "$target"
fi
printf 'Mode: %s; checkout: %s\n' "$mode" "$(git rev-parse --short HEAD)"
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT

prepare() {
  local stack=$1 dir containers
  dir="$repo/compose/agnes/$stack"
  [[ -f $dir/compose.yaml ]] || { echo "$stack: missing definition" >&2; return 1; }
  if [[ -f $dir/secrets.env ]]; then
    "$sops" decrypt "$dir/secrets.env" > "$work/$stack.env" || return 1
  elif [[ -f $dir/.env ]]; then
    cp "$dir/.env" "$work/$stack.env" || return 1
  else
    : > "$work/$stack.env" || return 1
  fi
  # Never print rendered configuration: it contains environment secrets.
  (cd "$dir" && docker compose --env-file "$work/$stack.env" config --quiet) || return 1
  containers=$(cd "$dir" && docker compose --env-file "$work/$stack.env" ps -a -q) || return 1
  [[ -n $containers ]] || {
    echo "$stack: no existing containers; initial deployments require separate approval" >&2; return 1;
  }
  echo "$stack: configuration valid; existing project found"
}

retire_rdt() {
  local services containers id
  services=$(docker compose --env-file "$work/downloader.env" config --services) || return 1
  [[ -n $services ]] || return 1
  if grep -Fxq rdt <<< "$services"; then return 0; fi
  containers=$(docker ps -aq --filter label=com.docker.compose.project=downloader \
    --filter label=com.docker.compose.service=rdt \
    --filter "label=com.docker.compose.project.working_dir=$PWD") || return 1
  [[ -n $containers ]] || return 0
  while IFS= read -r id; do
    docker stop "$id" && docker rm "$id" || return 1
  done <<< "$containers"
}

apply_stack() {
  local stack=$1 dir envtmp
  local up=(-d --no-build --pull never --wait --wait-timeout 120)
  # A Git update can replace the alert script's bind-mounted inode.
  if [[ $mode == sync || $stack == docker-discord-alerts ]]; then up+=(--force-recreate); fi
  dir="$repo/compose/agnes/$stack"
  if [[ $stack == dozzle-jellyfin ]] && ! nft list table inet dozzle_hub >/dev/null; then
    echo "$stack: Dozzle hub port filter is not loaded" >&2
    return 1
  fi
  if [[ -f $dir/secrets.env ]]; then
    # Rename on the destination filesystem so publication is atomic.
    envtmp=$(mktemp "$dir/.env.XXXXXXXX") || return 1
    if ! install -m 600 "$work/$stack.env" "$envtmp" || ! mv -f -- "$envtmp" "$dir/.env"; then
      rm -f -- "$envtmp"
      return 1
    fi
  fi
  echo "$stack: pulling images and applying (containers may be recreated)"
  (
    cd "$dir" &&
      docker compose --env-file "$work/$stack.env" pull --quiet &&
      { [[ $stack != downloader ]] || retire_rdt; } &&
      docker compose --env-file "$work/$stack.env" up "${up[@]}" &&
      docker compose --env-file "$work/$stack.env" ps
  )
}

if [[ $mode = sync ]]; then
  failed=0
  for i in "${!stacks[@]}"; do
    stack=${stacks[i]}
    if prepare "$stack" && apply_stack "$stack" &&
       git update-ref "refs/deploy/agnes/$stack" "$target" "${pending[i]}"; then
      echo "$stack: deployed ${target:0:7}"
      if [[ -n ${OPS_DEPLOY_EVENTS:-} ]]; then printf 'deployed %s %.12s\n' "$stack" "$target" >> "$OPS_DEPLOY_EVENTS"; fi
    else
      echo "$stack: deploy failed; will retry" >&2
      if [[ -n ${OPS_DEPLOY_EVENTS:-} ]]; then printf 'failed %s %.12s\n' "$stack" "$target" >> "$OPS_DEPLOY_EVENTS"; fi
      failed=1
    fi
  done
  exit "$failed"
fi

# Validate everything before changing environment files or services.
for stack in "${stacks[@]}"; do prepare "$stack"; done
if [[ $mode = check ]]; then
  echo 'Check complete. No Git pull, image pull, environment replacement, or container update performed.'
  exit 0
fi
for stack in "${stacks[@]}"; do
  apply_stack "$stack"
done
echo 'Selected stacks applied successfully.'
