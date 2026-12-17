"""Exercise real PM selection and the external OHPM, Hvigor and HDC process boundaries."""

import json
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

TOOL = Path(__file__).resolve().parents[1] / "target" / "scoop-hmos"

# Run the compiled CLI with local stand-ins for the SDK and device.
CHILD = r"""
import json
import os
import sys
from pathlib import Path

name = Path(sys.argv[0]).name
args = sys.argv[1:]
env = os.environ
with Path(env["LOG"]).open("a") as log:
    log.write(json.dumps([name, args, str(Path.cwd()), env.get("SCOOP_HMOS_NO_SIGN")]) + "\n")
if name == "node":
    if args[0].endswith("/pm-cli.js"):
        assert args[1:] == ["install", "--all"]
    else:
        assert args[0].endswith("/hvigorw.js")
        if env.get("FAIL_BUILD"):
            print("compile failed", file=sys.stderr)
            sys.exit(7)
        hap = Path.cwd() / "output file.hap"
        if not env.get("MISSING"):
            hap.touch()
        print("ordinary Hvigor log")
        print("SCOOP_HMOS_PRODUCT=" + json.dumps({
            "hap": str(hap), "hdc": env["HDC"], "bundle": "dev.example.app", "ability": "App's Ability"
        }))
elif args == ["list", "targets"]:
    print("one\ntwo")
elif args[2] == "install":
    print("failed to install bundle" if env.get("FAIL_INSTALL") else "install bundle successfully")
elif args[2] == "shell":
    print("failed to start" if env.get("FAIL_LAUNCH") else "start ability successfully")
else:
    raise AssertionError(args)
"""


@unittest.skipUnless(os.name == "posix", "the SDK stand-ins use executable scripts")
class CliTests(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.root = Path(work.name).resolve()
        self.project = self.root / "Counter 示例"
        self.log = self.root / "log"
        self.sdk = self.root / "SDK Tools"
        hdc = self.root / "hdc"
        for script in [hdc, self.sdk / "tool/node/bin/node"]:
            script.parent.mkdir(parents=True, exist_ok=True)
            script.write_text("#!/usr/bin/env python3\n" + CHILD, encoding="utf-8")
            script.chmod(0o755)
        (self.sdk / "tool/jre").mkdir()
        self.env = dict(os.environ, HDC=str(hdc), LOG=str(self.log), SCOOP_HMOS_HOME=str(self.sdk))
        self.invoke("new", "--group", "dev.example", "--name", "counter")

    def invoke(self, action, *args, code=0, **env):
        result = subprocess.run(
            [TOOL, action, self.project, *args],
            env={**self.env, **env},
            capture_output=True,
            text=True,
            timeout=30,
        )
        self.assertEqual(result.returncode, code, result.stdout + result.stderr)
        return result

    def calls(self):
        return [json.loads(line) for line in self.log.read_text().splitlines()]

    def test_install_and_launch(self):
        result = self.invoke("run", "--device", "two", "--profile=release", "--no-sign")
        self.assertIn("ordinary Hvigor log", result.stdout)
        self.assertNotIn("SCOOP_HMOS_PRODUCT=", result.stdout)
        self.assertIn("Started dev.example.app on two", result.stdout)
        pm, build, devices, install, launch = self.calls()
        self.assertEqual(pm[2], str(self.project / "hmos"))
        self.assertIn("buildMode=release", build[1])
        self.assertIn("enableSignTask=false", build[1])
        self.assertEqual(build[3], "1")
        self.assertEqual(devices[1], ["list", "targets"])
        hap = self.project / "hmos/output file.hap"
        self.assertEqual(install[1], ["-t", "two", "install", "-r", str(hap)])
        self.assertEqual(
            launch[1],
            ["-t", "two", "shell", r"aa start -b 'dev.example.app' -a 'App'\''s Ability'"],
        )

    def test_ambiguous_device_and_signing(self):
        result = self.invoke("run", code=1, SCOOP_HMOS_NO_SIGN="1")
        self.assertIn("--device", result.stderr)
        _, build, devices = self.calls()
        self.assertIn("buildMode=debug", build[1])
        self.assertNotIn("enableSignTask=false", build[1])
        self.assertIsNone(build[3])
        self.assertEqual(devices[1], ["list", "targets"])

    def test_failed_build_does_not_install_an_old_hap(self):
        self.invoke("build")
        result = self.invoke("run", "--device", "two", code=1, FAIL_BUILD="1")
        self.assertIn("compile failed", result.stderr)
        self.assertEqual([call[0] for call in self.calls()], ["node"] * 4)

    def test_missing_hap(self):
        result = self.invoke("run", code=1, MISSING="1")
        self.assertIn("did not produce", result.stderr)
        self.assertEqual(len(self.calls()), 2)

    def test_hdc_can_fail_despite_zero_exit_status(self):
        failed = self.invoke("run", "--device", "two", code=1, FAIL_INSTALL="1")
        self.assertIn("installation failed", failed.stderr)
        self.assertEqual(self.calls()[-1][1][2], "install")
        failed = self.invoke("run", "--device", "one", code=1, FAIL_LAUNCH="1")
        self.assertIn("launch failed", failed.stderr)
        self.assertNotIn("Started", failed.stdout)


if __name__ == "__main__":
    unittest.main()
