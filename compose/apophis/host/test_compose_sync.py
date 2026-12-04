import os
from pathlib import Path
import subprocess
import tempfile
import unittest


SCRIPT = Path(__file__).with_name("compose-sync.sh").resolve()
REF = "refs/deploy/apophis/home"


class ComposeSyncTest(unittest.TestCase):
    def git(self, cwd, *args):
        return subprocess.check_output(["git", *args], cwd=cwd, text=True).strip()

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        root = Path(tmp.name)
        self.remote = root / "remote"
        self.remote.mkdir()
        self.git(self.remote, "init", "-q", "-b", "main")
        self.git(self.remote, "config", "user.name", "Test")
        self.git(self.remote, "config", "user.email", "test@example.org")
        self.commit("compose/apophis/home/compose.yaml", "baseline")
        self.live = root / "live"
        self.git(root, "clone", "-q", str(self.remote), str(self.live))
        self.baseline = self.git(self.live, "rev-parse", "HEAD")
        self.git(self.live, "update-ref", REF, self.baseline)
        self.log = root / "docker.log"
        bin_dir = root / "bin"
        bin_dir.mkdir()
        for name, body in {
            "flock": "exit 0",
            "docker": 'echo "$*" >> "$DOCKER_LOG"\n'
                      'case " $* " in\n'
                      '  *" ps "*) [ "$STOPPED" = 1 ] || echo container ;;\n'
                      '  *" up "*) [ "$FAIL_UP" != 1 ] ;;\n'
                      'esac',
        }.items():
            executable = bin_dir / name
            executable.write_text("#!/bin/sh\n" + body + "\n")
            executable.chmod(0o755)
        self.env = dict(os.environ, PATH=f"{bin_dir}:{os.environ['PATH']}",
                        APOPHIS_COMPOSE_ROOT=str(self.live), DOCKER_LOG=str(self.log),
                        STOPPED="0", FAIL_UP="0")

    def commit(self, name, data):
        path = self.remote / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(data)
        self.git(self.remote, "add", name)
        self.git(self.remote, "commit", "-qm", data)
        return self.git(self.remote, "rev-parse", "HEAD")

    def sync(self, **env):
        return subprocess.run(["bash", str(SCRIPT)], env=self.env | env,
                              capture_output=True, text=True)

    def test_failed_deploy_retries_after_git_already_advanced(self):
        target = self.commit("compose/apophis/home/compose.yaml", "update")
        self.assertNotEqual(self.sync(FAIL_UP="1").returncode, 0)
        self.assertEqual(self.git(self.live, "rev-parse", "HEAD"), target)
        self.assertEqual(self.git(self.live, "rev-parse", REF), self.baseline)
        self.assertEqual(self.sync().returncode, 0)
        self.assertEqual(self.git(self.live, "rev-parse", REF), target)
        self.assertEqual(self.log.read_text().count(" up "), 2)
        self.assertEqual(self.sync().returncode, 0)
        self.assertEqual(self.log.read_text().count(" up "), 2)

    def test_stopped_stack_stays_stopped(self):
        self.commit("compose/apophis/home/compose.yaml", "update")
        self.assertEqual(self.sync(STOPPED="1").returncode, 0)
        self.assertNotIn(" up ", self.log.read_text())
        self.assertEqual(self.git(self.live, "rev-parse", REF), self.baseline)

    def test_other_stack_files_not_advanced(self):
        self.commit("compose/apophis/home/compose.yaml", "update")
        self.commit("compose/apophis/caddy/compose.yaml", "another stack")
        self.assertNotEqual(self.sync().returncode, 0)
        self.assertFalse(self.log.exists())
        self.assertEqual(self.git(self.live, "rev-parse", "HEAD"), self.baseline)
