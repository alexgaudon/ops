#!/usr/bin/env python3
"""Notify Discord once per observed deployment failure, without forwarding logs."""
import json
import os
from pathlib import Path
import re
import subprocess
import sys


HOSTS = {
    "Apophis": (
        "ag@10.0.0.50",
        "systemctl show ops-compose-sync.service -p Result -p ExecMainStatus --value",
        "journalctl -u ops-compose-sync.service",
    ),
    "Agnes": (
        "root@10.0.0.5",
        "if test -f /mnt/pool/ops-tools/compose-sync/status; then "
        "cat /mnt/pool/ops-tools/compose-sync/status; else echo inactive; fi",
        "/mnt/pool/ops-tools/compose-sync/last-run.log",
    ),
}


def check(host, remote, command):
    output = subprocess.check_output(
        ["/usr/bin/ssh", "-oBatchMode=yes", "-oStrictHostKeyChecking=yes",
         "-oConnectTimeout=5", remote, command], text=True, timeout=15,
    ).splitlines()
    if host == "Agnes":
        if len(output) == 1 and output[0] in ("ok", "inactive"):
            return None
        if len(output) == 1 and re.fullmatch(r"failed [0-9]+", output[0]):
            return output[0]
    elif "success" in output and "0" in output:
        return None
    elif len(output) == 2 and any(re.fullmatch(r"[a-z-]+", x) for x in output):
        return "failed"
    raise ValueError(f"Unexpected status response from {host}")


def post(message):
    subprocess.run(
        [str(Path.home() / ".kimaki/bin/kimaki"), "send", "--channel",
         "1559228680717471786", "--notify-only", "--agent", "build",
         "--name", "Homelab deploy alert", "--prompt", message,
         "--user", "489123999889227776"], check=True, timeout=30,
    )


def main():
    if sys.argv[1:] == ["--test"]:
        post("**Test: Homelab deploy alert.** No deployment failed and no host was changed.")
        return
    os.umask(0o077)
    path = Path.home() / ".kimaki" / "ops-deploy-alert-state.json"
    state = json.loads(path.read_text()) if path.exists() else {}
    for host, (remote, cmd, logs) in HOSTS.items():
        try:
            incident = check(host, remote, cmd)
        except (subprocess.SubprocessError, ValueError) as error:
            print(f"{host}: could not check deploy status ({error})", file=sys.stderr)
            continue
        if incident and incident != state.get(host):
            post(f"**{host} automatic deploy failed.** Check `{logs}` on {host}. "
                 "The deploy job will retry pending changes.")
        state[host] = incident
        tmp = path.with_suffix(".tmp")
        tmp.write_text(json.dumps(state) + "\n")
        tmp.replace(path)


if __name__ == "__main__":
    main()
