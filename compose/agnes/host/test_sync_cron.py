import json
import os
from pathlib import Path
import stat
import subprocess
import tempfile
import time
import unittest


SCRIPT = Path(__file__).resolve().with_name("sync-cron.sh")
NOTIFY = SCRIPT.parents[3] / "tools" / "deploy-notify.sh"


class SyncCronTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        root = Path(temp.name)
        self.state = root / "state"
        self.state.mkdir()
        (self.state / "webhook").write_text("https://discord.com/api/webhooks/123/test\n")
        self.failures = self.state / "failures"
        self.last_log = self.state / "last-run.log"
        self.status = self.state / "status"
        self.notifications = root / "notifications"
        repo = root / "repo"
        host = repo / "compose" / "agnes" / "host"
        host.mkdir(parents=True)
        (host / "compose-update.sh").write_text('printf "%s\\n" "$OUTPUT"; exit "$RESULT"\n')
        (repo / "tools").mkdir()
        (repo / "tools" / NOTIFY.name).write_bytes(NOTIFY.read_bytes())
        bash_env = root / "bash-env"
        # Stand-ins for Linux-only commands and the Discord network call.
        bash_env.write_text('''
flock() { return 0; }
timeout() { shift; "$@"; }
curl() {
  while [[ $1 != --data-binary ]]; do shift; done
  printf '%s\\n' "$2" >> "$NOTIFICATIONS"
}
''')
        self.env = dict(os.environ, BASH_ENV=str(bash_env), AGNES_OPS_ROOT=str(repo),
                        AGNES_SYNC_STATE=str(self.state), NOTIFICATIONS=str(self.notifications))

    def run_cron(self, result, output):
        run = subprocess.run(["bash", str(SCRIPT)], capture_output=True, text=True,
                             env=self.env | {"RESULT": str(result), "OUTPUT": output})
        self.assertEqual(run.returncode, 0 if result in (69, 75) else result, run.stderr)

    def test_retry_and_recovery_preserve_failure_logs(self):
        self.run_cron(1, "first failure")
        incident = self.status.read_text()
        self.run_cron(124, "retry timed out")
        self.assertEqual(self.status.read_text(), incident)
        self.run_cron(0, "clean retry")

        self.assertEqual(self.status.read_text(), "ok\n")
        self.assertEqual(self.last_log.read_text(), "clean retry\n")
        logs = list(self.failures.iterdir())
        self.assertEqual(len(logs), 2)
        self.assertEqual({p.read_text() for p in logs}, {"first failure\n", "retry timed out\n"})
        for log in logs:
            self.assertRegex(log.name, r"^failure-\d{8}T\d{6}Z-exit-(1|124)-\w+\.log$")
            self.assertEqual(stat.S_IMODE(log.stat().st_mode), 0o600)
        self.assertEqual(stat.S_IMODE(self.failures.stat().st_mode), 0o700)
        messages = self.notifications.read_text().splitlines()
        self.assertEqual(len(messages), 1)
        content = json.loads(messages[0])["content"]
        self.assertIn("/compose-sync/failures/", content)
        self.assertNotIn("first failure", content)

    def test_connection_failure_is_archived_without_notifying(self):
        self.run_cron(1, "deploy failed")
        incident = self.status.read_text()
        notifications = self.notifications.read_text()
        self.run_cron(69, "Git remote unreachable")

        archive, = self.failures.glob("*-exit-69-*.log")
        self.assertEqual(archive.read_text(), "Git remote unreachable\n")
        self.assertEqual(self.status.read_text(), incident)
        self.assertEqual(self.notifications.read_text(), notifications)

    def test_overlap_does_not_replace_or_archive_logs(self):
        self.run_cron(0, "last actual run")
        self.run_cron(75, "maintenance in progress")
        self.assertEqual(self.last_log.read_text(), "last actual run\n")
        self.assertFalse(self.failures.exists())

    def test_success_prunes_only_expired_failure_logs(self):
        self.failures.mkdir()
        expired = self.failures / "failure-20260101T090000Z-exit-1-expired.log"
        recent = self.failures / "failure-20260102T090000Z-exit-1-recent.log"
        unrelated = self.failures / "notes.log"
        for path, days in ((expired, 15), (recent, 13), (unrelated, 30)):
            path.touch()
            age = time.time() - days * 86400
            os.utime(path, (age, age))

        self.run_cron(0, "nothing pending")
        self.assertEqual(set(self.failures.iterdir()), {recent, unrelated})
