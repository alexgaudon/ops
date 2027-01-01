# WoW profession tracker on Apophis

Discord bot from [`alexgaudon/wow-prof-tracker`](https://github.com/alexgaudon/wow-prof-tracker).
Every Discord user tracks their own characters and dashboard and is pinged when
a craft is ready.

* `compose.yaml` pins the published image by digest and keeps the SQLite
  database at `/srv/compose/compose/apophis/wow-prof-tracker/data/bot.db`.
  The absolute path keeps the database in place across Doco-CD revisions.
* The bot token lives in the root-owned, mode `0600` file
  `/etc/ops-deploy/wow-prof-tracker-token` and is exposed to the container as a
  Docker secret.
* The GHCR package is private. See the [Apophis controller runbook](../host/README.md#ghcr-credentials) for registry access and token rotation.
* `pull_policy: always` pulls the pinned digest during deploys. To deploy a new
  build, replace the digest in Git; to roll back, change it back. Pinning avoids
  Doco-CD redeploy loops when `latest` is republished with identical image
  contents under a new manifest digest. Digest changes do not roll back database
  changes.
* The first install was started from this directory, then the verified baseline
  was recorded under `refs/deploy/apophis/wow-prof-tracker`.
