"""Forward live Docker exits and restarts as plain Discord messages."""

import http.client
import json
import os
from pathlib import Path
import re
import sys
import time
from urllib.parse import urlencode, urlsplit


EVENTS_PATH = "/events?" + urlencode({"filters": json.dumps({
    "type": ["container"], "event": ["die", "restart"],
})})


def message(event, host):
    if not isinstance(event, dict) or event.get("Type") != "container":
        return None
    actor = event.get("Actor")
    attrs = actor.get("Attributes") if isinstance(actor, dict) else None
    timestamp = event.get("time")
    if not isinstance(attrs, dict) or type(timestamp) is not int or timestamp <= 0:
        return None
    if attrs.get("com.docker.compose.project") == "docker-discord-alerts":
        return None
    name = attrs.get("name")
    if not isinstance(name, str) or not re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9_.-]{0,254}", name):
        return None
    if event.get("Action") == "die":
        code = str(attrs.get("exitCode"))
        detail = f"❌ Exit code {code}" if re.fullmatch(r"-?[0-9]{1,10}", code) else "❌ Exited"
    elif event.get("Action") == "restart":
        detail = "🔄 Restarted"
    else:
        return None
    return f"📦 `{name}` · 💻 {host} · {detail} · 🕐 <t:{timestamp}:f>"


def docker_events():
    connection = http.client.HTTPConnection("docker-api", 2375, timeout=5)
    try:
        connection.connect()
        # The proxy closes idle streams after an hour; quiet hosts are normal.
        connection.sock.settimeout(3700)
        connection.request("GET", EVENTS_PATH)
        with connection.getresponse() as response:
            if response.status != 200:
                raise OSError(f"Docker event stream returned HTTP {response.status}")
            for line in response:
                try:
                    yield json.loads(line)
                except ValueError:
                    log("Ignoring malformed Docker event")
    finally:
        connection.close()


def log(text):
    print(text, file=sys.stderr, flush=True)


def send(webhook, content):
    body = json.dumps({"content": content, "allowed_mentions": {"parse": []}})
    target = webhook.path + (f"?{webhook.query}" if webhook.query else "")
    for attempt in range(2):
        connection = http.client.HTTPSConnection(webhook.hostname, webhook.port, timeout=10)
        try:
            connection.request("POST", target, body, {"Content-Type": "application/json"})
            with connection.getresponse() as response:
                status = response.status
                retry_after = response.getheader("Retry-After")
        except (OSError, ValueError, http.client.HTTPException):
            # Never log exceptions, URLs, or response bodies from webhook requests.
            log("Discord webhook request failed")
            return
        finally:
            connection.close()
        if 200 <= status < 300:
            log("Discord alert delivered")
            return
        if status == 429 and attempt == 0:
            try:
                delay = float(retry_after)
            except (TypeError, ValueError):
                delay = 1
            if 0 <= delay <= 10:
                time.sleep(delay)
                continue
        log(f"Discord webhook returned HTTP {status}")
        return


def main():
    try:
        webhook = urlsplit(Path("/run/secrets/events-webhook").read_text().strip())
        if (webhook.scheme != "https" or not webhook.hostname or not webhook.path
                or webhook.username is not None or webhook.port == 0):
            raise ValueError
    except (OSError, ValueError):
        log("Missing or invalid HTTPS event webhook secret")
        return 1

    host = os.environ["ALERT_HOST"]
    while True:
        try:
            for event in docker_events():
                if content := message(event, host):
                    send(webhook, content)
        except (OSError, http.client.HTTPException):
            log("Docker event stream unavailable; reconnecting")
        time.sleep(1)


if __name__ == "__main__":
    sys.exit(main())
