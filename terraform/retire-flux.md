# Retire Flux with the cluster offline

The Kubernetes nodes are staying off. Jellyfin goes through Caddy to Agnes,
and Immich still runs on Agnes without its old public route. Don't run
`flux uninstall`, `tofu apply`, or `tofu destroy` for this cleanup.

1. In [GitHub deploy keys](https://github.com/alexgaudon/ops/settings/keys),
   delete **Flux** (ID `122956014`, read/write). Leave **apophis** in place.
   In Discord, delete the Flux alert webhook under **Integrations → Webhooks**
   for the server that received the alerts. Track that in [#144].
2. From the checkout that holds the existing OpenTofu state, run the command
   below with `-dry-run` first and verify it matches only the remaining Flux
   entries. Then rerun without `-dry-run`. The command forgets the resources;
   it doesn't contact Kubernetes or revoke any credentials. Keep any state
   backups private: they can still contain the old private key and age identity.

   ```sh
   tofu -chdir=terraform state rm -dry-run \
     flux_bootstrap_git.bootstrap \
     kubernetes_secret_v1.sops_age \
     github_repository_deploy_key.flux \
     tls_private_key.flux
   ```

3. After merging the removal, remove the unused `age_secret_key`,
   `github_app_id`, and `github_app_installation_id` entries from local tfvars.
   The GitHub App PEM is no longer needed by this project. Confirm it isn't used
   elsewhere before discarding or revoking it. Leave the Compose SOPS identities
   and rules alone; [#123] tracks that migration separately.

[#123]: https://github.com/alexgaudon/ops/issues/123
[#144]: https://github.com/alexgaudon/ops/issues/144
