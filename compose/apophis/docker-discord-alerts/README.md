# Docker event alerts on Apophis

This project posts one plain Discord message per container exit or restart:

> 📦 `tallyo-server-prod` · 💻 Apophis · ❌ Exit code 137 · 🕐 18 December 2026 7:01 PM

The monitor uses the existing Docker event webhook and leaves deploy summaries
alone. It reads live events through a private proxy that only allows
`GET /events`. It ignores its own project, reconnects if the stream closes, and
doesn't replay missed events. No ports are published.

The sync timer skips projects that don't already have containers. On a fresh
host, start only this project from the Apophis checkout, then record the verified
deployed revision under `refs/deploy/apophis/docker-discord-alerts`.

Refresh the installed sync helper following the [host instructions](../host/README.md)
so future changes to the shared alert script also trigger a redeploy.
