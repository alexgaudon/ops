# SparkyFitness on Apophis

Open [SparkyFitness](https://sparkyfitness.internal.misery.systems/) from the
LAN. Caddy is the only ingress; none of the three containers publish host ports.

## First deploy

Create the external Docker network `sparkyfitness-ingress` on Apophis before
deploying the Caddy change. The Compose sync timer doesn't create new stacks.
From the checked-out SparkyFitness stack directory on Apophis, create a
root-owned `.env` with mode `0600` and set:

- `SPARKY_FITNESS_DB_PASSWORD` and `SPARKY_FITNESS_APP_DB_PASSWORD`: two
  independent values from `openssl rand -hex 32`.
- `SPARKY_FITNESS_API_ENCRYPTION_KEY`: a third value from `openssl rand -hex 32`.
- `BETTER_AUTH_SECRET`: a value from `openssl rand -base64 32`.
- `SPARKY_FITNESS_DISABLE_SIGNUP=false` for initial registration only.

Run `docker compose up -d --wait`, then seed `refs/deploy/apophis/sparkyfitness`
with the deployed revision. Check `/api/health/ready` through HTTPS. The first
account becomes the admin. After creating it, remove the signup override from
`.env` and run `docker compose up -d --wait` again to close registration.

PostgreSQL, uploads and local backups live under `data/`. Keep a separate copy
of the database, uploads and `.env` before relying on the service for personal
data. Keep the database credentials and encryption key when redeploying.
