# Apophis pull-based deployment

Doco-CD manages all 15 Apophis projects. The legacy systemd deploy timer and
service are retired. Dozzle's firewall and Tallyo's backup timer remain separate.
Inspect deploy results with `docker compose logs controller` from
`/srv/doco-cd/apophis`. The private Discord relay sends completed deploys to
the shared deploy channel and sends deployment failures, polling outages after
three consecutive failures, and polling recoveries to the Apophis channel.
It reuses the existing host webhook files outside Git. Alert bodies identify
the run without posting raw error text. Docker lifecycle alerts are unchanged.

## Doco-CD

The [controller configuration](doco-cd/) runs a pinned controller from
`/srv/doco-cd/apophis`. It polls public GitHub `main` and reads the
[Apophis deployment list](../../../.doco-cd.apophis.yml). Install the
corresponding legacy exclusion before adding a project to that list.

The updated legacy scripts skip a stack when a marker with its exact project
name exists under `/etc/ops-deploy/doco-cd-owned`. Install and verify both
updated scripts before creating any markers. Compare the installed manual
updater with the repo version first: it can have host-specific differences.
Manage markers as root under the same lock used by the legacy scripts. A
marker does not prevent Git from updating the old checkout; a migrated stack
must not depend on mutable config files in that checkout.

### Cutover and recovery notes

Pushing the cutover commit to `main` changes what the live poller will deploy.
Stage it on a branch first. Before promoting it:

1. Confirm live project names, image availability, and the mount and secret
   paths on Apophis. Verify a fresh Tallyo backup and a consistent Lootsheet
   backup. Keep the original Compose inputs and image IDs for rollback.
2. In an isolated validation run, check Doco-CD's SOPS decryption and Caddy's
   generated configs, including the internal CA, private routes, and dashboard.
   The Caddy overrides generate config from the deployed revision at startup;
   do not run the legacy reload scripts against those containers. Confirm both
   Caddy builds and Preview Proxy can run from release artifacts.
3. In a maintenance window, stop the controller and wait for any legacy job to
   finish. Under the legacy lock, mark the 11 additional projects as Doco-CD
   owned before promoting the commit. Install the updated controller definition
   with its read-only secret mounts before starting it again. Check that the
   Dozzle nftables filter is loaded (and persists independently of deployment).
4. Verify public, internal, and preview routes, Caddy Traffic logs, Docker
   alerts, the Dozzle connection, bot readiness, and existing app data. Confirm
   named volumes were reused and the Tallyo backup job still works. The old
   timer was retired after a scheduled GitHub deploy and its revert were verified.

If the first run fails, stop Doco-CD and wait for it to exit before restoring
affected stacks from the saved baseline. Leave volumes in place. Remove a
project's ownership marker only once the legacy deployer can safely own it.

### GHCR credentials

The private tracker image uses a Docker config encrypted with SOPS for Apophis's
age key. Install `doco-cd/ghcr-config.sops.json` alongside the host's controller
Compose file in `/srv/doco-cd/apophis`. Install `doco-cd-apophis-ghcr.service`
under `/etc/systemd/system`, run `systemctl daemon-reload`, and enable and start
the unit before applying the controller Compose change. On boot the unit runs
before Docker restores containers. It decrypts to a root-only directory on
`/run` (tmpfs) that the controller mounts read-only. The token is not passed
through the container environment.

To rotate the token on Apophis, use a classic PAT with only `read:packages`
from an account that can read the package. Run the following in a root shell;
enter the token at Docker's hidden password prompt and substitute the username
if needed. Use the Apophis public recipient from the encrypted file's SOPS
metadata and commit only the resulting encrypted file.

```sh
set -eu
umask 077
temp=$(mktemp -d /run/doco-cd-ghcr-rotate.XXXXXXXX)
trap 'rm -f "$temp/config.json"; rmdir "$temp"' EXIT
docker --config "$temp" login ghcr.io -u alexgaudon
sops encrypt --age "$APOPHIS_AGE_RECIPIENT" "$temp/config.json" > ghcr-config.sops.json
```

Install the new encrypted file on the host, then restart
`doco-cd-apophis-ghcr.service`. The controller re-reads the mounted config on
registry lookups, so it doesn't need a restart for token rotation.
