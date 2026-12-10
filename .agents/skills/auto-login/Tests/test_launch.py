"""Host CLI tests: iOS test targets cannot execute the macOS launch helper."""

import json
import os
import plistlib
from pathlib import Path
import subprocess
import tempfile
import unittest


class LaunchTests(unittest.TestCase):
    def setUp(self):
        self.repository = Path(__file__).resolve().parents[4]
        self.script = self.repository / ".agents/skills/auto-login/Scripts/launch.sh"
        self.temporary = tempfile.TemporaryDirectory(prefix="auto-login-tests-")
        self.addCleanup(self.temporary.cleanup)
        self.directory = Path(self.temporary.name)
        binary_directory = self.directory / "bin"
        binary_directory.mkdir()
        self.log = self.directory / "calls.jsonl"
        xcrun = binary_directory / "xcrun"
        xcrun.write_text("""#!/usr/bin/env python3
import json, os, plistlib, sys
with open(os.environ['TEST_CALLS'], 'a') as output:
    output.write(json.dumps({'args': sys.argv[1:], 'credentials': {
        key: value for key, value in os.environ.items()
        if key.startswith('SIMCTL_CHILD_DEBUG_LOGIN_')},
        'plain': {key: os.environ[key] for key in ('SECRET', 'USERNAME') if key in os.environ}}) + '\\n')
container = os.environ.get('TEST_CONTAINER')
if sys.argv[2:3] == ['get_app_container']:
    print(container or 'Mock simulator process')
    sys.exit(0)
if container and sys.argv[2:3] == ['launch'] and 'SIMCTL_CHILD_DEBUG_LOGIN_SECRET' in os.environ \\
        and 'TEST_NO_SAVE' not in os.environ and 'TEST_SAVE_AFTER_SLEEPS' not in os.environ:
    with open(os.path.join(container, 'Library/Preferences/com.automattic.woocommerce.plist'), 'wb') as prefs:
        plistlib.dump({'defaultStoreID': -1}, prefs)
print('Mock simulator process')
""")
        xcrun.chmod(0o700)
        self.sleeps = self.directory / "sleeps.log"
        sleep = binary_directory / "sleep"
        sleep.write_text("""#!/usr/bin/env python3
import json, os, plistlib, sys
with open(os.environ['TEST_SLEEPS'], 'a') as output:
    output.write(sys.argv[1] + '\\n')
container, after = os.environ.get('TEST_CONTAINER'), os.environ.get('TEST_SAVE_AFTER_SLEEPS')
if container and after and len(open(os.environ['TEST_SLEEPS']).read().split()) == int(after):
    with open(os.environ['TEST_CALLS'], 'a') as output:
        output.write(json.dumps({'args': ['simctl', 'store-saved'], 'credentials': {}, 'plain': {}}) + '\\n')
    with open(os.path.join(container, 'Library/Preferences/com.automattic.woocommerce.plist'), 'wb') as prefs:
        plistlib.dump({'defaultStoreID': -1}, prefs)
""")
        sleep.chmod(0o700)
        self.environment = dict(os.environ, PATH=str(binary_directory) + os.pathsep + os.environ["PATH"],
                                TEST_CALLS=str(self.log), TEST_SLEEPS=str(self.sleeps))
        for key in list(self.environment):
            if key.startswith("SIMCTL_CHILD_DEBUG_LOGIN_"):
                del self.environment[key]
        self.site = "https://fixture.jurassic.ninja"
        self.marker = self.directory / "must-not-exist"
        self.secret = "fake-secret $(touch " + str(self.marker) + ") with spaces"
        self.data = "SITE_URL={}\nUSERNAME=demo\nWP_PASSWORD={}\n".format(self.site, self.secret)
        self.file = self.directory / "credentials.env"
        self.file.write_text(self.data)
        self.file.chmod(0o600)

    def run_launch(self, arguments, success=True, shell="/bin/bash", rejected_before_launch=True):
        for path in (self.log, self.sleeps):
            if path.exists():
                path.unlink()
        result = subprocess.run([shell, "-x", str(self.script)] + arguments,
                                env=self.environment, universal_newlines=True,
                                stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        self.assertEqual(result.returncode == 0, success, result.stderr)
        self.assertNotIn(self.secret, result.stdout + result.stderr)
        self.assertNotIn("user:secret@", result.stdout + result.stderr)
        calls = [json.loads(line) for line in self.log.read_text().splitlines()] if self.log.exists() else []
        calls = [call for call in calls if call["args"][1] != "get_app_container"]
        if not success and rejected_before_launch:
            self.assertEqual(calls, [], "Rejected input reached simctl")
        return calls

    def file_arguments(self, site=None, path=None):
        return ["--from-environment", "fixture-udid", site or self.site, str(path or self.file)]

    def test_file_launch_when_valid_then_keeps_secret_literal_and_relaunches_without_credentials(self):
        # Given / When: run the native macOS shell and Homebrew shell when installed.
        shells = ["/bin/bash"]
        if Path("/opt/homebrew/bin/bash").exists():
            shells.append("/opt/homebrew/bin/bash")
        for shell in shells:
            with self.subTest(shell=shell):
                calls = self.run_launch(self.file_arguments(site=self.site + "/"), shell=shell)
                # Then: no secret output, shell execution, or credentials on the plain relaunch.
                self.assertEqual([call["args"][1] for call in calls], ["terminate", "launch", "terminate", "launch"])
                self.assertEqual(calls[1]["credentials"]["SIMCTL_CHILD_DEBUG_LOGIN_SECRET"], self.secret)
                self.assertEqual(calls[1]["credentials"]["SIMCTL_CHILD_DEBUG_LOGIN_AUTH_TYPE"], "wporg")
                self.assertEqual(calls[1]["credentials"]["SIMCTL_CHILD_DEBUG_LOGIN_USERNAME"], "demo")
                self.assertEqual(calls[-1]["credentials"], {})
                self.assertFalse(self.marker.exists())

    def test_file_launch_when_caller_has_debug_variables_then_plain_relaunch_clears_them(self):
        # Given
        for name in ("SITE_ADDRESS", "USERNAME", "SECRET", "AUTH_TYPE", "STORE_ID"):
            self.environment["SIMCTL_CHILD_DEBUG_LOGIN_" + name] = "stale-caller-value"
        # When
        calls = self.run_launch(self.file_arguments())
        # Then
        self.assertEqual(calls[1]["credentials"]["SIMCTL_CHILD_DEBUG_LOGIN_SECRET"], self.secret)
        self.assertNotIn("SIMCTL_CHILD_DEBUG_LOGIN_STORE_ID", calls[1]["credentials"])
        self.assertEqual(calls[-1]["credentials"], {})

    def test_launch_when_caller_exports_SECRET_and_USERNAME_then_no_command_inherits_credentials(self):
        # Given
        self.environment["SECRET"] = "caller-secret"
        self.environment["USERNAME"] = "caller-user"
        self.write_profile()
        for arguments in [self.file_arguments(), ["--profile", "fixture-udid"]]:
            with self.subTest(arguments=arguments[0]):
                # When
                self.run_launch(arguments)
                # Then: every simctl call, the container lookup included.
                calls = [json.loads(line) for line in self.log.read_text().splitlines()]
                self.assertEqual([call["plain"] for call in calls], [{}] * len(calls))

    def test_file_launch_when_site_or_permissions_are_wrong_then_rejects_before_launch(self):
        # Given / When / Then
        self.run_launch(self.file_arguments(site="https://other.example"), success=False)
        self.file.chmod(0o644)
        self.run_launch(self.file_arguments(), success=False)
        self.file.chmod(0o600)
        for site in ["http://fixture.example", "https:///missing-host", "https://user:secret@fixture.example",
                     "https://fixture.example?token=secret", "https://fixture.example#secret",
                     "https://fixture.example/ bad", "https://fixture.example\\other",
                     "https://user:secret@[broken", "https://user:secret@fixture.example\uff0fother"]:
            with self.subTest(site=site):
                self.file.write_text(self.data.replace(self.site, site))
                self.run_launch(self.file_arguments(site=site), success=False)

    def test_file_launch_when_path_is_unsafe_then_rejects_before_launch(self):
        # Given
        symlink = self.directory / "linked.env"
        symlink.symlink_to(self.file)
        fifo = self.directory / "pipe.env"
        os.mkfifo(str(fifo), 0o600)
        # When / Then: also reject non-regular files without blocking on a FIFO.
        for path in [symlink, fifo, self.directory, "relative.env"]:
            with self.subTest(path=path):
                self.run_launch(self.file_arguments(path=path), success=False)
        descriptor, filename = tempfile.mkstemp(prefix=".auto-login-test-", dir=str(self.repository))
        try:
            with os.fdopen(descriptor, "w") as output:
                output.write(self.data)
            self.run_launch(self.file_arguments(path=filename), success=False)
        finally:
            os.unlink(filename)

    def test_file_launch_when_data_is_invalid_then_rejects_before_launch(self):
        # Given
        invalid = [self.data.replace("WP_PASSWORD=", "APP_PASSWORD="), self.data + "USERNAME=second\n", self.data.replace("WP_PASSWORD=", "UNEXPECTED="),
                   self.data.replace("USERNAME=demo\n", ""), self.data.replace(self.secret, ""),
                   self.data + "\0", self.data + "X" * 65537]
        # When / Then
        for data in invalid:
            with self.subTest(case=invalid.index(data)):
                self.file.write_text(data)
                self.run_launch(self.file_arguments(), success=False)
        self.file.write_bytes(b"\xff")
        self.run_launch(self.file_arguments(), success=False)

    def write_profile(self, name="default", **overrides):
        profile_directory = self.directory / "config/woocommerce-ios/auto-login/profiles"
        profile_directory.mkdir(parents=True, exist_ok=True)
        profile = dict(connection="WP_API", site_url=self.site + "/", username="demo", password=self.secret)
        profile.update(overrides)
        path = profile_directory / (name + ".json")
        path.write_text(json.dumps(profile))
        path.chmod(0o600)
        self.environment["XDG_CONFIG_HOME"] = str(self.directory / "config")
        return path

    def test_profile_launch_when_valid_then_uses_application_password_and_relaunches_without_credentials(self):
        # Given
        self.write_profile()
        self.write_profile("other", username="other-user")
        # When
        default_calls = self.run_launch(["--profile", "fixture-udid"])
        named_calls = self.run_launch(["--profile", "fixture-udid", "other"])
        # Then
        credentials = default_calls[1]["credentials"]
        self.assertEqual(credentials["SIMCTL_CHILD_DEBUG_LOGIN_AUTH_TYPE"], "applicationPassword")
        self.assertEqual(credentials["SIMCTL_CHILD_DEBUG_LOGIN_SITE_ADDRESS"], self.site)
        self.assertEqual(credentials["SIMCTL_CHILD_DEBUG_LOGIN_SECRET"], self.secret)
        self.assertEqual(default_calls[-1]["credentials"], {})
        self.assertEqual(named_calls[1]["credentials"]["SIMCTL_CHILD_DEBUG_LOGIN_USERNAME"], "other-user")
        self.assertFalse(self.marker.exists())

    def test_profile_launch_when_profile_is_unsafe_or_invalid_then_rejects_before_launch(self):
        # Given / When / Then
        self.run_launch(["--profile", "fixture-udid", "missing"], success=False)
        self.write_profile()
        for name in ["../default", ".hidden", "a" * 65]:
            with self.subTest(name=name):
                self.run_launch(["--profile", "fixture-udid", name], success=False)
        malformed_sites = ["https:///missing-host", "https://user:secret@fixture.example", "https://fixture.example?token=secret",
                           "https://fixture.example#secret", "https://fixture.example/ bad", "https://fixture.example\\other",
                           "https://user:secret@[broken", "https://user:secret@fixture.example／other"]
        for overrides in [dict(connection="WPCOM"), dict(site_url="http://fixture.example"), dict(username=""),
                          dict(password=None)] + [dict(site_url=site) for site in malformed_sites]:
            with self.subTest(overrides=overrides):
                self.write_profile(**overrides)
                self.run_launch(["--profile", "fixture-udid"], success=False)
        self.write_profile().chmod(0o644)
        self.run_launch(["--profile", "fixture-udid"], success=False)
        self.write_profile().write_text("not json")
        self.run_launch(["--profile", "fixture-udid"], success=False)

    def make_container(self, saved_store=False):
        preferences = self.directory / "container/Library/Preferences"
        preferences.mkdir(parents=True, exist_ok=True)
        if saved_store:
            with open(str(preferences / "com.automattic.woocommerce.plist"), "wb") as output:
                plistlib.dump({"defaultStoreID": 7}, output)
        self.environment["TEST_CONTAINER"] = str(self.directory / "container")

    def sleep_calls(self):
        return self.sleeps.read_text().split() if self.sleeps.exists() else []

    def test_launch_when_seeding_saves_store_then_relaunches_only_after_it_is_saved(self):
        # Given
        self.make_container()
        self.environment["TEST_SAVE_AFTER_SLEEPS"] = "3"
        # When
        calls = self.run_launch(self.file_arguments())
        # Then
        self.assertEqual([call["args"][1] for call in calls], ["terminate", "launch", "store-saved", "terminate", "launch"])
        self.assertEqual(self.sleep_calls(), ["0.5"] * 3)

    def test_launch_when_seeding_never_saves_store_then_fails_and_leaves_it_running(self):
        # Given
        self.make_container()
        self.environment["TEST_NO_SAVE"] = "1"
        # When
        calls = self.run_launch(self.file_arguments(), success=False, rejected_before_launch=False)
        # Then
        self.assertEqual(self.sleep_calls(), ["0.5"] * 40)
        self.assertEqual([call["args"][1] for call in calls], ["terminate", "launch"])

    def test_launch_when_container_is_unknown_or_store_already_saved_then_uses_fixed_wait(self):
        # Given / When / Then
        self.run_launch(self.file_arguments())
        self.assertEqual(self.sleep_calls(), ["3"])
        self.make_container(saved_store=True)
        self.run_launch(self.file_arguments())
        self.assertEqual(self.sleep_calls(), ["3"])

    def test_positional_launch_when_auth_type_is_supported_then_preserves_compatibility(self):
        # Given / When / Then
        base = ["fixture-udid", self.site, "demo", "fake-password"]
        for arguments, auth_type in [(base, "wporg"), (base + ["applicationPassword"], "applicationPassword"),
                                     (base + ["wpcom", "123456"], "wpcom")]:
            with self.subTest(auth_type=auth_type):
                calls = self.run_launch(arguments)
                self.assertEqual(calls[1]["credentials"]["SIMCTL_CHILD_DEBUG_LOGIN_AUTH_TYPE"], auth_type)
                if auth_type == "wpcom":
                    self.assertEqual(calls[1]["credentials"]["SIMCTL_CHILD_DEBUG_LOGIN_STORE_ID"], "123456")

    def test_launch_when_arguments_are_incomplete_or_invalid_then_rejects_before_launch(self):
        # Given / When / Then
        base = ["fixture-udid", self.site, "demo", "fake-password"]
        for arguments in [[], ["--profile"], ["--profile", "fixture-udid", "default", "extra"], self.file_arguments()[:-1],
                          base + ["wpcom"], base + ["unsupported"]]:
            with self.subTest(arguments=arguments):
                self.run_launch(arguments, success=False)


if __name__ == "__main__":
    unittest.main()
