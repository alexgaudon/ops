# Retire the offline Kubernetes cluster from OpenTofu

After merging, use the checkout that holds the existing state. Don't start
Kubernetes or run `tofu destroy`. The DigitalOcean module no longer has any
entries in this checkout's state.

## Forget only the offline resources

Preview the state change first. The current state has 36 matching entries:
retired Talos modules, Kubernetes and Helm objects, and the old HTTP data
source. Rerun without `-dry-run` once the list matches. Keep the state backup
private; it contains cluster credentials. This step doesn't delete remote
resources or files on the NFS server.

```sh
tofu -chdir=terraform state rm -dry-run \
  data.http.ip_resp \
  data.talos_client_configuration.config \
  helm_release.cert_manager \
  helm_release.csi_nfs \
  helm_release.metallb \
  helm_release.traefik \
  kubectl_manifest.metallb_default_l2_announcement \
  kubectl_manifest.metallb_ip_pool \
  kubernetes_manifest.letsencrypt_issuer \
  kubernetes_manifest.letsencrypt_staging_issuer \
  kubernetes_manifest.traefik_dashboard \
  kubernetes_manifest.traefik_dashboard_auth \
  kubernetes_manifest.traefik_https_redirect \
  kubernetes_namespace_v1.cert_manager \
  kubernetes_namespace_v1.metallb_system \
  kubernetes_namespace_v1.tailscale \
  kubernetes_namespace_v1.traefik \
  kubernetes_secret_v1.certmanager_cloudflare_token \
  kubernetes_secret_v1.tailscale_auth \
  kubernetes_secret_v1.traefik_dashboard_auth \
  kubernetes_storage_class_v1.nfs \
  talos_cluster_kubeconfig.config \
  talos_machine_bootstrap.cluster \
  talos_machine_secrets.secrets \
  module.control_plane_node \
  module.worker_node
```

## Review the Cloudflare and Tailscale changes

Leave `cloudflare_dns_record.cluster` and `tailscale_tailnet_key.k8s` in state
so OpenTofu can clean up the three `cluster.ops.misery.systems` records and
the old Kubernetes auth key (if the key hasn't expired). Don't remove them
with `state rm`, which would only forget them.

Remove any leftover local variable assignments other than
`cloudflare_api_token`, `home_public_ipv4`, and `tailscale_api_key`. Run
`tofu -chdir=terraform init` and `tofu -chdir=terraform plan`. Review the plan
before applying. This cleanup shouldn't change the Caddy or Proxmox DNS
records, the `hosts.misery.systems` aliases, or the Tailscale access policy.
