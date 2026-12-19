import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


SCRIPT = Path(__file__).with_name("compose-sync.sh").resolve()
MANUAL = SCRIPT.with_name("compose-update.sh")
TOOLS = SCRIPT.parents[3] / "tools"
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
        self.ownership = root / "doco-cd-owned"
        self.ownership.mkdir()
        bin_dir = root / "bin"
        bin_dir.mkdir()
        self.script = bin_dir / "ops-compose-sync"
        shutil.copyfile(SCRIPT, self.script)
        shutil.copyfile(TOOLS / "deploy-fetch.sh", bin_dir / "deploy-fetch.sh")
        self.state = root / "notify"
        self.secret = root / "webhook"
        self.secret.write_text("https://discord.com/api/webhooks/123/test\n")
        self.discord = root / "discord.log"
        for name, body in {
            "flock": "exit 0",
            "git": 'if [ "$1" = fetch ] && [ -n "$FETCH_ERROR" ]; then\n'
                   '  printf "%s\\n" "$FETCH_ERROR" >&2; exit 128\n'
                   'fi\nexec "$REAL_GIT" "$@"',
            "curl": 'printf "%s\\n" "$*" >> "$DISCORD_LOG"',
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
                         APOPHIS_DOCO_CD_OWNERSHIP_DIR=str(self.ownership),
                        REAL_GIT=shutil.which("git"), FETCH_ERROR="", DISCORD_LOG=str(self.discord),
                        ABSENT="", FAIL_UP="0", EXTRA_STACK="", MISSING_FILTER="0")

    def commit(self, name, data):
        path = self.remote / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(data)
        self.git(self.remote, "add", name)
        self.git(self.remote, "commit", "-qm", data)
        return self.git(self.remote, "rev-parse", "HEAD")

    def sync(self, **env):
        return subprocess.run(["bash", str(self.script)], env=self.env | env,
                              capture_output=True, text=True)

    def notify(self, status):
        subprocess.run(["bash", str(TOOLS / "deploy-notify.sh"), "Apophis", "systemd",
                        str(self.secret), str(self.state)], check=True,
                       env=self.env | dict(SERVICE_RESULT="exit-code", EXIT_CODE="exited",
                                           EXIT_STATUS=str(status)))

    def test_connection_failure_stays_local_but_other_fetch_errors_alert(self):
        error = "ssh: connect to host github.com port 22: Connection timed out"
        result = self.sync(FETCH_ERROR=error)
        self.assertEqual(result.returncode, 69)
        self.assertIn(error, result.stderr)
        self.notify(result.returncode)
        self.assertFalse(self.discord.exists())

        result = self.sync(FETCH_ERROR="git@github.com: Permission denied (publickey).")
        self.assertEqual(result.returncode, 1)
        self.notify(result.returncode)
        self.assertIn("automatic deploy failed", self.discord.read_text())
        self.notify(69)
        self.notify(1)
        self.assertEqual(len(self.discord.read_text().splitlines()), 1)
        self.assertFalse(self.log.exists())
        self.assertEqual(self.git(self.live, "rev-parse", REF), self.baseline)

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

    def test_owned_stack_skips_baseline_check_and_deploy(self):
        (self.ownership / "home").touch()
        self.git(self.live, "update-ref", "-d", REF)
        self.commit("compose/apophis/home/compose.yaml", "owned update")
        target = self.commit("compose/apophis/caddy-traffic/compose.yaml", "legacy update")
        result = self.sync()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertNotIn("-p home ", self.log.read_text())
        self.assertIn("-p caddy-traffic -f compose.yaml up ", self.log.read_text())
        self.assertEqual(self.git(self.live, "rev-parse", self.traffic_ref), target)

    def test_manual_paths_skip_owned_apps_and_caddy_reload(self):
        for stack in ("home", "caddy", "caddy-internal", "preview-proxy"):
            (self.ownership / stack).touch()
        for stack in ("caddy", "caddy-internal", "preview-proxy"):
            self.commit(f"compose/apophis/{stack}/compose.yaml", f"{stack} baseline")
        self.commit("compose/apophis/host/caddy-reload.sh", "exit 42")

        def manual(*args):
            return subprocess.run(["bash", str(MANUAL), *args], env=self.env,
                                  capture_output=True, text=True)

        result = manual("--reload-caddy")
        self.assertEqual(result.returncode, 1)
        self.assertIn("Doco-CD owns caddy", result.stderr)
        self.assertFalse(self.log.exists())
        result = manual("--previews")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertNotIn("compose ", self.log.read_text())
        result = manual()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.log.read_text().count("compose up "), 3)

    def test_shared_alert_script_change_redeploys_monitor_stack(self):
        stack = "docker-discord-alerts"
        ref = f"refs/deploy/apophis/{stack}"
        self.commit(f"compose/apophis/{stack}/compose.yaml", "alert stack")
        baseline = self.commit("tools/docker-event-alerts.py", "alert script")
        self.git(self.live, "pull", "-q", "--ff-only")
        self.git(self.live, "update-ref", ref, baseline)
        target = self.commit("tools/docker-event-alerts.py", "updated alert script")
        result = self.sync(EXTRA_STACK=stack)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.git(self.live, "rev-parse", ref), target)
        self.assertIn(f"-p {stack} -f compose.yaml up -d --build --force-recreate", self.log.read_text())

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
