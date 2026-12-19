# Dozzle for Agnes and Apophis

The [internal Dozzle UI](https://dozzle.internal.misery.systems/) runs on Agnes.
It lists Agnes's local containers and connects to the Apophis agent for remote
logs. Container actions require a Dozzle login. Shell access is off on both hosts.

## Host setup

- On Apophis, install `dozzle-agent.nft` under `/opt/dozzle-agent` and enable
  `dozzle-agent-filter.service` so the filter loads before Docker. Start the
  `dozzle-agent` project from the tracked stack directory under `/srv/compose`.
- On Agnes, copy `dozzle-hub.nft` and `dozzle-hub-start.sh` to the stack's
  ignored `data/` directory. TrueNAS Post Init task 2 runs the installed startup
  script, which loads the filter before starting the existing hub. If no hub
  container exists, the script fails after loading the filter; it never falls
  back to the shared checkout. Check the Agnes controller's next poll and
  deployment logs to recover the hub through Doco-CD. If Docker alone is
  restarted, rerun the startup script. Keep `data/ui/` private and provision its
  `users.yml` for Dozzle's simple authentication. The compose mounts use the
  persistent `/mnt/pool/ops/compose/agnes/dozzle-jellyfin/data` paths so
  Doco-CD can deploy from an artifact without moving the UI data or TLS pair.
- Both stacks need the same private TLS pair in their respective
  `data/agent-tls/` directories. Generate a dedicated pair on a trusted machine:

  ```sh
  umask 077
  mkdir -p data/agent-tls
  openssl genpkey -algorithm Ed25519 -out data/agent-tls/dozzle_key.pem
  openssl req -new -x509 -key data/agent-tls/dozzle_key.pem \
    -subj /CN=homelab-dozzle-agent -days 730 -out data/agent-tls/dozzle_cert.pem
  ```

  Keep the private key mode `0600` and out of Git and chat. Rotate it on both
  hosts before expiry. Dozzle's built-in pair is shared across installations.
  The agent needs the local Docker socket; no Docker API port is published.

Verify that logs load and follow on both hosts. Verify TCP `7007` and direct
TCP `8099` are unreachable from an unrelated LAN client. The existing rules
limit those ports to Agnes and the internal Caddy source, respectively.

## Deployment

On Apophis, the Doco-CD controller manages `dozzle-agent`. On Agnes, the Doco-CD
controller manages `dozzle-jellyfin` with the same port filter and Post Init
startup hook in place. Changes to the compose definition are deployed by Doco-CD;
the filter remains a separate boot-managed prerequisite.

Bump both image tags in the same PR. The jobs run independently, so a failed
deploy can leave the hub and agent temporarily on different versions. Check
that the hub still sees both hosts after updating. To roll back an image update,
revert both tags in the same PR.

For migration from the paired deploy, pause `ops-dozzle-sync.timer`, remove the
old `COMPOSE_FILE` override from Agnes's local `.env`, and put the agent's TLS
files in the checkout's ignored `data/agent-tls/` directory. Recreate the existing
projects from the tracked manifests before seeding their normal deploy refs.
Keep both firewall rules and boot hooks. Once the projects are verified, remove
the old sync units and revoke the dedicated forced-command SSH key on Agnes.
