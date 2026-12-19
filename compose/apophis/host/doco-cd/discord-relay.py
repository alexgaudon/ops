"""Route Doco-CD's notification payload to fixed Discord destinations."""
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
from pathlib import Path
import re
from urllib.error import URLError
from urllib.request import HTTPRedirectHandler, Request, build_opener


def destination(level, title):
    if level == "failure" or title == "Poll Job recovered":
        return "host"
    if level == "success" and title == "Deployment completed":
        return "deploys"
    return None


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


class Handler(BaseHTTPRequestHandler):
    def reply(self, status):
        self.send_response(status)
        self.send_header("Content-Length", "0")
        self.end_headers()

    def do_GET(self):
        self.reply(200 if self.path == "/health" else 404)

    def do_POST(self):
        if self.path != "/notify":
            return self.reply(404)
        try:
            size = int(self.headers.get("Content-Length", "0"))
            if not 0 < size <= 16384:
                raise ValueError
            data = json.loads(self.rfile.read(size))
            level, title, body = (data[k] for k in ("type", "title", "body"))
            if not all(isinstance(x, str) for x in (level, title, body)):
                raise ValueError
        except (ValueError, KeyError, TypeError):
            return self.reply(400)
        route = destination(level, title)
        if route is None:
            return self.reply(200)
        try:
            url = Path(f"/run/secrets/discord-{route}").read_text().strip()
            if not re.fullmatch(r"https://discord\.com/api/webhooks/\d+/[A-Za-z0-9_-]+", url):
                raise ValueError
            payload = {"content": body[:1900], "allowed_mentions": {"parse": []}}
            request = Request(url, data=json.dumps(payload).encode(),
                              headers={"Content-Type": "application/json", "User-Agent": "Apophis-Deploy-Relay/1.0"})
            with build_opener(NoRedirect).open(request, timeout=10):
                pass
        except (OSError, ValueError, URLError):
            return self.reply(502)
        print(f"Delivered {level} notification to {route}", flush=True)
        self.reply(200)


if __name__ == "__main__":
    HTTPServer(("0.0.0.0", 8000), Handler).serve_forever()
