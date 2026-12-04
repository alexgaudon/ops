# Docker event alerts on Apophis

This monitor reports container exits and restarts to the existing Discord
event webhook. It does not replace the host's deploy summary. Normal deploys can
also generate container events. Do not use this monitor as an uptime check:
the pinned upstream build does not normalize Docker's health-status events.

The monitor has no direct socket mount. Its private proxy allows only Docker
event streaming and metadata reads. Container inspection can still expose
container environment variables; treat the monitor as trusted. No ports are
published. The webhook stays in the existing root-owned secret file, and the
monitor's logs are disabled because upstream request errors can contain it.

The sync timer skips projects that don't already have containers. For the
first install after merge, start only this project from the Apophis checkout,
then record the verified deployed revision under
`refs/deploy/apophis/docker-discord-alerts`.
