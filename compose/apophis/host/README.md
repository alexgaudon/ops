# Apophis pull-based deployment

The five-minute timer checks GitHub `main`. It redeploys changed stacks that
already have a Compose project using their checked-in `compose.yaml` directly.
A merge approves deployment, including for stateful stacks. A stopped project
with existing containers can be started by a change. The timer does not create
new projects, remove volumes, or remove orphaned containers.

The Dozzle agent uses this timer after its Compose project is enrolled. Its
port filter remains a separate systemd unit.

Each project has a `refs/deploy/apophis/<stack>` ref. Before replacing the pilot,
verify and seed each existing project's actual deployed baseline, not necessarily
the current checkout. The timer refuses to advance the checkout if an existing
project's baseline is missing or divergent. Fast-forwarding the shared checkout
can change bind-mounted files before the corresponding project is reconciled.

```sh
# For each existing project without a deployment ref:
git update-ref "refs/deploy/apophis/$stack" "$verified_baseline_sha" ''

# From the checkout, as root. The manual updater must already use the same lock.
install -m 0644 tools/deploy-fetch.sh /usr/local/sbin/deploy-fetch.sh
install -m 0755 compose/apophis/host/compose-sync.sh /usr/local/sbin/ops-compose-sync
install -m 0755 tools/deploy-notify.sh /usr/local/sbin/ops-deploy-notify
install -m 0644 compose/apophis/host/ops-compose-sync.{service,timer} /etc/systemd/system/
systemctl daemon-reload
systemctl enable --now ops-compose-sync.timer
```

`journalctl -u ops-compose-sync.service` shows which stacks ran. A ref advances
after Compose wait and any stack-specific reload succeed. Failed stacks with
containers are retried without reapplying successful stacks. Compose wait does
not verify ingress or roll back a migration. Pause the timer with
`systemctl disable --now ops-compose-sync.timer`; an in-flight deploy may
still be running.

Provision a Discord webhook URL in the root-owned, mode `0600` file
`/etc/ops-deploy/webhook`, outside Git. At the end of a run, the systemd stop
hook posts one Discord summary with the stacks attempted, their results, and
the target revision. Successful runs with no changes stay quiet. Failures
before a stack is attempted alert once until the next successful run. Git fetch
connection failures stay in the journal and retry on the next timer run without
posting to Discord. The hook never copies logs into Discord or changes the
deploy result.

## Doco-CD bootstrap

The [bootstrap configuration](doco-cd/) runs a pinned controller from
`/srv/doco-cd/apophis`. Its inline paused placeholder lets it poll public
GitHub `main` without deploying any stack or reading repository deploy
definitions. Do not remove the placeholder until the host-specific deployment
file and the matching legacy exclusions are ready.

The updated legacy scripts skip a stack when a marker with its exact project
name exists under `/etc/ops-deploy/doco-cd-owned`. Install and verify both
updated scripts before creating any markers. Compare the installed manual
updater with the repo version first: it can have host-specific differences.
Manage markers as root under the same lock used by the legacy scripts. A
marker does not prevent Git from updating the old checkout; a migrated stack
must not depend on mutable config files in that checkout.
