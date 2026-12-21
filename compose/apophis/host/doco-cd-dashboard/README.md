# Doco-CD Dashboard on Apophis

Open [the Doco-CD dashboard](https://doco-cd.internal.misery.systems/) from the
LAN. Sign in as `ops`. Internal Caddy requires Basic Auth over HTTPS before
proxying to the dashboard; the app itself runs with the viewer role. The Ops
tenant shows both Apophis and Agnes. Use [Dozzle](https://dozzle.internal.misery.systems/)
for raw controller logs.

The Apophis loopback listener is also available as an SSH fallback:

```sh
ssh -N -o ExitOnForwardFailure=yes -L 18080:127.0.0.1:18080 ag@10.0.0.50
```

Then open <http://127.0.0.1:18080/>.

## Host configuration

- Install this Compose project at `/srv/doco-cd/dashboard` and the controller
  override alongside the controller's Compose file at `/srv/doco-cd/apophis`.
- Provision a dedicated key on the host. Put the same key in the controller's
  `dashboard-api-keys.yml` (root-owned, mode `0600`) and in the dashboard's
  `apophis-api-key` (UID `185`, mode `0400`). The controller entry uses only
  `runs:read`, `jobs:read`, `sync_windows:read`, and `projects:inspect`.
- Repeat the controller override on Agnes and install the proxy at
  `/mnt/pool/ops-tools/doco-cd-dashboard-api`. Give the proxy its own IP-SAN
  TLS certificate for `10.0.0.5`, and import only its public certificate into
  the dashboard's `agnes-trust.p12` trust store. The proxy forwards only GET
  requests on the listed paths from Apophis. Keep the certificate and pinned
  trust store in sync when rotating the certificate.
- Install the Agnes key as `agnes-api-key` with the same owner and mode as
  `apophis-api-key`. The two controller keys must be different.
- Create the ingress with `docker network create --internal doco-cd-dashboard-ingress`
  before deploying internal Caddy. Put a Caddy fragment containing
  `import doco_dashboard_proxy <bcrypt-hash>` in
  `/srv/compose/compose/apophis/caddy-internal/data/doco-cd-dashboard/auth.caddy`.
  Keep this directory root-owned. Without a fragment Caddy returns 503.
- Validate the projects and recreate the controllers to load their keys.
  Start the Agnes proxy and the dashboard with `docker compose up -d` from
  their project directories, then deploy the internal Caddy route.
- To remove the dashboard, bring its Compose project down, remove the
  controller override, and recreate the controller to revoke its key.
