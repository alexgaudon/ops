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
        self.commit("compose/apophis/caddy-traffic/compose.yaml", "traffic baseline")
        self.commit("compose/apophis/not-running/compose.yaml", "unstarted baseline")
        self.commit("compose/apophis/dozzle-agent/compose.yaml", "agent baseline")
        self.live = root / "live"
        self.git(root, "clone", "-q", str(self.remote), str(self.live))
        self.baseline = self.git(self.live, "rev-parse", "HEAD")
        self.git(self.live, "update-ref", REF, self.baseline)
        self.traffic_ref = "refs/deploy/apophis/caddy-traffic"
        self.git(self.live, "update-ref", self.traffic_ref, self.baseline)
        self.log = root / "docker.log"
        bin_dir = root / "bin"
        bin_dir.mkdir()
        for name, body in {
            "flock": "exit 0",
            "nft": 'test "$*" = "list table inet dozzle_agent" && [ "$MISSING_FILTER" = 0 ]',
            "docker": 'echo "$*" >> "$DOCKER_LOG"\n'
                      'case " $* " in\n'
                      '  " ps -a "*) for stack in home caddy-traffic $EXTRA_STACK; do\n'
                      '    [ "$ABSENT" != "$stack" ] || continue\n'
                      '    dir="$APOPHIS_COMPOSE_ROOT/compose/apophis/$stack"\n'
                      '    echo "$stack|$dir|$dir/compose.yaml"\n'
                      '  done ;;\n'
                      '  *" up "*) case " $* " in *" -p $FAIL_UP "*) exit 1;; esac ;;\n'
                      'esac',
        }.items():
            executable = bin_dir / name
            executable.write_text("#!/bin/sh\n" + body + "\n")
            executable.chmod(0o755)
        self.env = dict(os.environ, PATH=f"{bin_dir}:{os.environ['PATH']}",
                        APOPHIS_COMPOSE_ROOT=str(self.live), DOCKER_LOG=str(self.log),
                        ABSENT="", FAIL_UP="0", EXTRA_STACK="", MISSING_FILTER="0")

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
        self.assertNotEqual(self.sync(FAIL_UP="home").returncode, 0)
        self.assertEqual(self.git(self.live, "rev-parse", "HEAD"), target)
        self.assertEqual(self.git(self.live, "rev-parse", REF), self.baseline)
        self.assertEqual(self.sync().returncode, 0)
        self.assertEqual(self.git(self.live, "rev-parse", REF), target)
        self.assertEqual(self.log.read_text().count(" up "), 2)
        self.assertEqual(self.sync().returncode, 0)
        self.assertEqual(self.log.read_text().count(" up "), 2)

    def test_stack_with_no_containers_is_skipped(self):
        self.commit("compose/apophis/home/compose.yaml", "update")
        self.assertEqual(self.sync(ABSENT="home").returncode, 0)
        self.assertNotIn(" up ", self.log.read_text())
        self.assertEqual(self.git(self.live, "rev-parse", REF), self.baseline)

    def test_one_stack_failure_does_not_retry_successful_stack(self):
        self.commit("compose/apophis/home/compose.yaml", "update")
        target = self.commit("compose/apophis/caddy-traffic/compose.yaml", "dashboard update")
        self.assertNotEqual(self.sync(FAIL_UP="home").returncode, 0)
        self.assertEqual(self.git(self.live, "rev-parse", REF), self.baseline)
        self.assertEqual(self.git(self.live, "rev-parse", self.traffic_ref), target)
        self.assertEqual(self.sync().returncode, 0)
        self.assertEqual(self.log.read_text().count(" up "), 3)

    def test_unstarted_stack_is_not_deployed(self):
        self.commit("compose/apophis/not-running/compose.yaml", "unstarted update")
        self.assertEqual(self.sync().returncode, 0)
        self.assertNotIn(" up ", self.log.read_text())

    def test_missing_live_baseline_blocks_checkout(self):
        self.git(self.live, "update-ref", "-d", self.traffic_ref)
        self.commit("compose/apophis/home/compose.yaml", "update")
        self.assertNotEqual(self.sync().returncode, 0)
        self.assertEqual(self.git(self.live, "rev-parse", "HEAD"), self.baseline)

    def test_dozzle_agent_waits_for_filter_before_deploying(self):
        ref = "refs/deploy/apophis/dozzle-agent"
        self.git(self.live, "update-ref", ref, self.baseline)
        target = self.commit("compose/apophis/dozzle-agent/compose.yaml", "agent update")
        result = self.sync(EXTRA_STACK="dozzle-agent", MISSING_FILTER="1")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("port filter is not loaded", result.stderr)
        self.assertNotIn(" pull ", self.log.read_text())
        self.assertEqual(self.git(self.live, "rev-parse", ref), self.baseline)
        self.assertEqual(self.sync(EXTRA_STACK="dozzle-agent").returncode, 0)
        self.assertIn("-p dozzle-agent -f compose.yaml up ", self.log.read_text())
        self.assertEqual(self.git(self.live, "rev-parse", ref), target)
