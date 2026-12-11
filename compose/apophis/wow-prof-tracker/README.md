# WoW profession tracker on Apophis

Discord bot from [`alexgaudon/wow-prof-tracker`](https://github.com/alexgaudon/wow-prof-tracker).
Every Discord user tracks their own characters and dashboard and is pinged when
a craft is ready.

* `compose.yaml` runs `ghcr.io/alexgaudon/wow-prof-tracker:latest` and keeps the
  SQLite database at `./data/bot.db`.
* The bot token lives in the root-owned, mode `0600` file
  `/etc/ops-deploy/wow-prof-tracker-token` and is exposed to the container as a
  Docker secret.
* The GHCR package is private, so the image is side-loaded on the host:

  ```sh
  docker save ghcr.io/alexgaudon/wow-prof-tracker:latest \
    | ssh ag@10.0.0.50 'sudo docker load'
  ```

  `pull_policy: never` keeps Compose from attempting an anonymous pull. Once the
  package is public (or the host logs in to GHCR), switch the policy to
  `always` so the sync timer can update the image.
* The first install was started from this directory, then the verified baseline
  was recorded under `refs/deploy/apophis/wow-prof-tracker`.
