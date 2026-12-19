# Doco-CD migration: Apophis and Agnes

Replace the custom Git-to-Compose deployers one stack at a time. Leave backups,
firewall rules, and other host jobs in place. On Apophis, the tracker pilot
applied a local Git commit, reused the existing image and SQLite data, and
reconnected to Discord. The original deployer took back ownership after the
test. The first permanent cutover still needs to prove GitHub polling.

## 1. Prepare both hosts

- Inventory live projects on each host, including stopped and host-only
  projects. Record their Compose project names, effective config sources,
  running image IDs, volume names, bind mounts, secrets, dependencies, and
  deploy and backup jobs. Compare against the live deployment baseline, not
  just GitHub `main`. Flag pending upgrades and local differences; don't deploy
  either accidentally as part of adoption.
- Run a pinned Doco-CD release per host, polling GitHub with explicit targets
  such as `.doco-cd.apophis.yml` and `.doco-cd.agnes.yml`. Start with webhook/API
  access disabled, no published ports, no auto-discovery, no event-driven
  reconciliation, and `remove_orphans: false`. Protect the deployment branch:
  the Docker socket gives the controller broad authority over its host. Use a
  read-only, repo-scoped credential if GitHub authentication is needed.
- Keep the controller's storage persistent and private. Use a persistent
  dataset and a supported TrueNAS startup path on Agnes; don't install packages
  into the TrueNAS OS. Prove that each controller reads only its own target,
  including when a target config is absent, before assigning live stacks.
- Add an explicit exclusion for Doco-CD-owned stacks to **both** scheduled and
  manual legacy deploy paths before enrolling the first stack. Test that the
  old jobs skip enrolled projects and still process the rest. Don't rely on
  Compose working-directory labels changing: the tracker pilot's unchanged
  config left its original container in place. Keep the two tools from
  deploying the same project, even during a rollback.
- Restore notification coverage: test that Discord receives a deployment
  failure and identifies the affected host, stack, and revision without exposing
  secrets. Check that no-op polls don't spam the channel.

## 2. Move stacks in waves

| Wave | Scope | Before moving on |
| --- | --- | --- |
| 1 | Apophis: WoW Prof Tracker only | Reuse the existing absolute data path, host token file, and side-loaded image (`pull_policy: never`). Verify a harmless change merged on GitHub reaches the bot, Discord reconnects, SQLite passes an integrity check, and a Git revert removes the test change. |
| 2 | Apophis: low-risk apps one at a time; start with a verified stateless app such as Misery Systems Web | Check the app through its normal URL and confirm unchanged polls leave the container alone. Preserve the existing image-update policy: keep Watchtower where needed, or switch that stack to pinned images and Git-driven releases separately. |
| 3 | Agnes: one verified low-risk stack, then remaining ordinary stacks on both hosts | Confirm the TrueNAS controller's storage and startup setup, and test mount, secret, and alert handling. For the alert stacks, verify how repo-relative scripts and HAProxy config resolve in Doco-CD's checkout. For Dozzle, preserve the firewall prechecks and test the hub/agent connection. |
| 4 | Stateful and infrastructure stacks, each in its own window | Follow the checks below. Don't combine adoption with a major app or schema upgrade. |

### Special cases

- **Preview proxy and Caddy:** Preserve the shared networks and verify the
  preview proxy dependency before either Caddy moves. Keep the Caddy build,
  route and certificate preparation, and reload behavior working; decide whether
  to publish pinned Caddy images or validate builds on the host. Preserve
  certificate state and verify public, internal, and preview routes end to end.
  Keep Caddy on the existing deployer until those checks are ready.
- **Apophis data and backups:** Point relative state mounts (such as the
  tracker's database and Lootsheet's data) at their existing absolute host paths
  for the first cutover. Preserve volume names. If data moves out of those paths
  later, update the nightly backup's discovery and verify a restore before
  dropping the old paths. Keep Tallyo's database backup and its scoped image
  updater intact unless explicitly replacing them.
- **Agnes storage and secrets:** Verify dataset mounts, permissions, device
  mappings, and SOPS or host-file secret handling before enrollment. Prevent a
  missing dataset from becoming an empty directory that the app starts against.
  Check media playback on Jellyfin, download and VPN behavior on Downloader,
  and access to existing data on NAS Media and Syncthing. Windows 1 was retired;
  Windows 2 remains outside the active migration until explicitly started.
  Check whether Downloader's legacy `rdt` cleanup is still needed; don't enable
  blanket orphan cleanup for it. Confirm Paperless's pending major-upgrade
  status against the live host and resolve it separately if still pending.

## 3. Cutover and rollback checklist

1. Record the known-good revision, effective deployment inputs, image IDs, and
   mount identities. Verify app-consistent backups for stateful stacks and
   retain the old Compose inputs and required images. Confirm the candidate
   config renders with its secrets without printing them. Keep the first
   Doco-CD deployment as close as possible to the live configuration.
2. During the stack's window, wait for legacy deploy work to finish, confirm
   its exclusion, then enable only that stack in Doco-CD. Expect a brief
   interruption if Compose recreates its container. Check the deployed revision,
   normal user-facing behavior, data paths, and alerting before proceeding.
3. If the change fails, stop or pause Doco-CD for that stack and confirm no
   deploy is still running before handing it back. Restore the known-good
   Compose definition and image with the same project name and mounts, check
   service health, then re-enroll the legacy deployer at the verified baseline.
   Never remove volumes as part of rollback. A Git revert won't undo a database
   migration or restore the previous image behind a mutable tag.
4. Retire each host's legacy timer or cron only after its last enrolled stack
   has passed a normal GitHub deploy and a no-op poll. Keep a manual recovery
   runbook, backups, and host prerequisites in place.

References: [Doco-CD cutover guide](https://doco.cd/latest/Migrating-from-Docker-Compose/),
[Apophis deployer](apophis/host/README.md), and
[Agnes deployer](agnes/host/README.md).
