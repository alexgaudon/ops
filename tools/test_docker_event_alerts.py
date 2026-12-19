import json
from pathlib import Path
import runpy
import unittest
from unittest.mock import patch
from urllib.parse import urlsplit


alerts = runpy.run_path(str(Path(__file__).with_name("docker-event-alerts.py")))


class EventAlertsTests(unittest.TestCase):
    def event(self, action, **attrs):
        return {"Type": "container", "Action": action, "time": 1797613260,
                "Actor": {"Attributes": {"name": "tallyo-server-prod", **attrs}}}

    def test_exit_and_restart_format(self):
        message = alerts["message"]
        self.assertEqual(message(self.event("die", exitCode="137"), "Apophis"),
                         "📦 `tallyo-server-prod` · 💻 Apophis · ❌ Exit code 137 · 🕐 <t:1797613260:f>")
        self.assertEqual(message(self.event("restart"), "Agnes"),
                         "📦 `tallyo-server-prod` · 💻 Agnes · 🔄 Restarted · 🕐 <t:1797613260:f>")
        self.assertIn("Exit code 0", message(self.event("die", exitCode="0"), "Agnes"))

    def test_ignores_own_project_and_unrelated_or_invalid_events(self):
        for event in (self.event("die", **{"com.docker.compose.project": "docker-discord-alerts"}),
                      self.event("start"), self.event("die", name="line\nbreak"), {}):
            self.assertIsNone(alerts["message"](event, "Agnes"))

    def test_discord_posts_plain_content_and_retries_rate_limit(self):
        webhook = urlsplit("https://discord.example/api/webhooks/example/token?thread_id=123")
        with (patch("http.client.HTTPSConnection") as https, patch("time.sleep") as sleep,
              patch("sys.stderr") as stderr):
            connection = https.return_value
            response = connection.getresponse.return_value.__enter__.return_value
            response.status = 429
            response.getheader.return_value = "0.25"
            sleep.side_effect = lambda _: setattr(response, "status", 204)
            alerts["send"](webhook, "one line")

        sleep.assert_called_once_with(0.25)
        self.assertIn("Discord alert delivered", str(stderr.write.call_args_list))
        self.assertEqual(connection.request.call_count, 2)
        method, target, body, headers = connection.request.call_args.args
        self.assertEqual((method, target), ("POST", "/api/webhooks/example/token?thread_id=123"))
        self.assertEqual(json.loads(body), {"content": "one line", "allowed_mentions": {"parse": []}})
        self.assertEqual(headers, {"Content-Type": "application/json"})

    def test_webhook_errors_do_not_log_url(self):
        webhook = urlsplit("https://discord.example/api/webhooks/example/secret-token")
        with patch("http.client.HTTPSConnection") as https, patch("sys.stderr") as stderr:
            https.return_value.request.side_effect = OSError(webhook.geturl())
            alerts["send"](webhook, "one line")
        self.assertIn("Discord webhook request failed", str(stderr.write.call_args_list))
        self.assertNotIn("secret-token", str(stderr.write.call_args_list))
