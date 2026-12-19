# Docker event alerts on Agnes

This project posts one plain Discord message per container exit or restart:

> 📦 `tallyo-server-prod` · 💻 Agnes · ❌ Exit code 137 · 🕐 18 December 2026 7:01 PM

The monitor uses the existing Docker event webhook and leaves deploy summaries
alone. It reads live events through a private proxy that only allows
`GET /events`. It ignores its own project, reconnects if the stream closes, and
doesn't replay missed events. No ports are published.

The five-minute Agnes sync deploys changes to this project once it has existing
containers and a verified `refs/deploy/agnes/docker-discord-alerts` baseline.
On a fresh host, start only this project from the Agnes checkout and verify the
running configuration before recording its deployed revision.
