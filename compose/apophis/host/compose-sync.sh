#!/bin/bash
# Installed separately from the checkout. Only explicitly enrolled stacks deploy.
set -euo pipefail
cd "${APOPHIS_COMPOSE_ROOT:-/srv/compose}"
root=$PWD
gitdir=$(git rev-parse --absolute-git-dir)
exec 9>"$gitdir/apophis-compose.lock"
flock -n 9 || exit 0
git fetch --quiet origin main
target=$(git rev-parse FETCH_HEAD)

# The pilot is stateless and uses the repo's live Compose project directory.
# Other stacks, including Dozzle, are not selected by this timer.
stack=home
dir=compose/apophis/$stack
ref=refs/deploy/apophis/$stack
if ! deployed=$(git rev-parse --verify -q "$ref"); then
  echo "Missing $ref; seed it with a verified live baseline before enabling sync" >&2
  exit 1
fi
if ! git merge-base --is-ancestor "$deployed" "$target"; then
  echo "Refusing to deploy: main rewound past $ref" >&2
  exit 1
fi
if git diff --quiet "$deployed" "$target" -- "$dir/"; then
  exit 0
fi
if [[ $(git symbolic-ref --quiet --short HEAD) != main ]] ||
   ! git diff --quiet HEAD -- || ! git merge-base --is-ancestor HEAD "$target"; then
  echo 'Refusing to sync a dirty, non-main, or divergent checkout' >&2
  exit 1
fi
# Git advances the entire shared checkout. Don't replace files other services
# might be bind-mounting just to deploy this one stack.
if ! git diff --quiet HEAD "$target" -- compose/apophis/ ":(exclude)$dir/" ':(exclude)compose/apophis/host/'; then
  echo 'Other Apophis stacks also changed; run the manual updater before retrying' >&2
  exit 1
fi

cd "$dir"
compose=(docker compose --project-directory "$PWD" -p "$stack" -f compose.yaml)
running=$("${compose[@]}" ps --status running -q homelab-home)
if [[ -z $running ]]; then
  echo "$stack: not running; leaving it stopped"
  exit 0
fi
cd "$root"
git merge --quiet --ff-only "$target"
cd "$dir"
"${compose[@]}" config --quiet
"${compose[@]}" pull --quiet --ignore-buildable
"${compose[@]}" up -d --build --force-recreate --wait --wait-timeout 60
git update-ref "$ref" "$target" "$deployed"
echo "$stack: deployed $(git rev-parse --short "$target")"
