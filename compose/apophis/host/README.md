# Apophis pull-based deployment

The five-minute timer deploys changes under the `home` stack on GitHub `main`.
The manual updater still handles the other stacks. Dozzle uses separate live
files, and Agnes, Paperless and OpenTofu are outside this pilot. Renovate still
requires manual merges.

When the home stack has pending changes and is running, sync fast-forwards the
shared checkout and reconciles only that Compose project. If the fast-forward
would also change another Apophis stack, the timer stops and logs that a manual
update is needed first. This avoids replacing another stack's bind-mounted
files during an unattended run. Do not widen the allowlist to migration-heavy
stacks without a separate rollout decision.

After verifying the running home stack against a specific baseline commit,
seed its deployed ref and install the scripts and systemd units as root:

```sh
cd /srv/compose
git update-ref refs/deploy/apophis/home "$verified_baseline_sha" ''
install -m 0755 compose/apophis/host/compose-update.sh /usr/local/bin/compose-update
install -m 0755 compose/apophis/host/compose-sync.sh /usr/local/sbin/ops-compose-sync
install -m 0644 compose/apophis/host/ops-compose-sync.{service,timer} /etc/systemd/system/
systemctl daemon-reload
systemctl enable --now ops-compose-sync.timer
```

Inspect runs with `journalctl -u ops-compose-sync.service`. The ref advances
only after Compose's wait succeeds. Compose checks container state and any
configured health checks; it does not check ingress. Failed deploys leave the
ref unchanged for retry. To pause retries, disable the timer with
`systemctl disable --now ops-compose-sync.timer`.
