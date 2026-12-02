# ops

This is a placeholder, more to come.

This repo houses everything related to my homelab. Three ThinkCentres run Proxmox. OpenTofu manages Cloudflare DNS and the Tailscale access policy.

- [Dev-proxy CLI](tools/dev-proxy/README.md): publish local dev previews through Apophis.
- [Flux retirement](terraform/retire-flux.md): clean up credentials and state without starting Kubernetes.
- [Kubernetes retirement](terraform/retire-kubernetes.md): clean up the old cluster state and records without starting Kubernetes.

Massive shoutout to Riley Flynn ([@nint8835](https://github.com/nint8835)) and his [ops repo](https://github.com/nint8835/ops) for ~~inspiring me to build this homelab~~ doing all of the heavy lifting.
