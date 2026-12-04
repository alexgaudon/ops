# Docker event alerts on Agnes

This standalone Compose project sends container exits and restarts to Agnes's
Docker event webhook. It leaves deploy summaries and their webhook alone.

The monitor reaches Docker through a private proxy that only allows event
streaming and metadata reads. Container inspection can still expose container
environment variables. No ports are published, and monitor logs are disabled
because upstream request errors can contain the webhook URL.

For the first install after merge, start only this project from the Agnes
checkout. It is separate from the currently enrolled merge-to-deploy stacks.
