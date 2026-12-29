"""A compiler error, an empty run or a crash cannot establish a regression."""
import signal
import os
import sys
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest import mock

import suite

TEST = "Modules/Tests/HardwareTests/StatementDescriptorTests.swift"


class SuiteTests(unittest.TestCase):
    def test_incomplete_runs_are_invalid(self):
        for log, status in [("error: missing import", 1), ("Test run with 0 tests in 0 suites passed after 0.1 seconds.", 0), ('➜ Test a() skipped: "needs a login"', 0),
                            ("Executed 0 tests, with 0 failures", 0), ("Test total() passed after 0.1 seconds.", 1), ("Test total() failed after 0.1 seconds.", 0),
                            ("Test total() passed after 0.1 seconds.\nTest total() failed after 0.1 seconds.", 1)]:
            with self.subTest(log=log, status=status), self.assertRaises(suite.Unsupported):
                suite.results(log, status)

    def test_results_from_both_frameworks(self):
        log = ("Test Case '-[AppTests.Total test_tax]' started.\nTest Case '-[AppTests.Total test_tax]' passed (0.1 seconds).\n"
               "Test Case '-[AppTests.Total test_fee]' failed (0.1 seconds).\n")
        self.assertEqual(suite.results(log, 1), {"AppTests.Total test_tax": True, "AppTests.Total test_fee": False})
        log = ("Test total() started.\nTest total() passed after 0.1 seconds.\nSuite Totals started.\nTest \"Shows skipped items\" failed after 0.1 seconds with 1 issue.\n"
               "Test sizes(value:) with 3 test cases passed after 0.1 seconds.\nSuite Totals failed after 0.1 seconds.\nTest run with 3 tests in 1 suite failed after 0.1 seconds.")
        self.assertEqual(suite.results(log, 1), {"total()": True, 'Totals."Shows skipped items"': False, "Totals.sizes(value:)": True})

    def test_same_test_name_in_different_suites_keeps_both_results(self):
        test = "scan_when_403_then_throws_unauthorized()"
        log = (f"Suite SelfHostedQRLoginRemoteTests started.\nTest {test} failed after 0.1 seconds.\nSuite SelfHostedQRLoginRemoteTests failed after 0.1 seconds.\n"
               f"Suite WPComQRLoginRemoteTests started.\nTest {test} passed after 0.1 seconds.\nSuite WPComQRLoginRemoteTests passed after 0.1 seconds.")
        self.assertEqual(suite.results(log, 1), {f"SelfHostedQRLoginRemoteTests.{test}": False, f"WPComQRLoginRemoteTests.{test}": True})

    def test_a_crash_fails_the_test_that_was_running(self):
        log = "Test one() started.\nTest one() passed after 0.1 seconds.\nTest two() started.\nFatal error: no value"
        self.assertEqual(suite.results(log, -5), {"one()": True, "two()": False})

    def test_a_crash_names_the_last_exception(self):
        output = "Thrown: A: caught\nThrown: B: CALayer position contains NaN\n"
        self.assertIn("The last exception was B: CALayer position contains NaN\n", suite.stop(output, -signal.SIGTRAP, {}))
        self.assertNotIn("exception", suite.stop(output, -signal.SIGKILL, {}))
        self.assertNotIn("exception", suite.stop("", -signal.SIGABRT, {}))

    def test_the_reason_of_a_nimble_failure_is_shown(self):
        log = ("<unknown>:0: error: -[M.A one] : Attempted to report a test failure to XCTest while no test case was running. The failure was:\n"
               "\"expected to eventually be true, got <false>\n\"\nIt occurred at: M/A.swift:12:5\nother")
        self.assertEqual(suite.problems(log), ["<unknown>:0: error: -[M.A one] : failed", '  "expected to eventually be true, got <false>', '  "', "  It occurred at: M/A.swift:12:5"])

    def test_a_failure_shows_its_values_and_its_whole_message(self):
        failure = ["\U00100884  Test a() recorded an issue at A.swift:7:21: Expectation failed: total == 3", "\U00100135  A rule breaks", "     1. Check out",
                   "\U00100135    total → 2"]
        log = ["\U001007c8  Test run started.", "\U00100135  Testing Library Version: 1", *failure, "\U00100884  Test a() failed after 0.1 seconds with 1 issue."]
        self.assertEqual([line.strip() for line in suite.problems("\n".join(log))], [line.strip() for line in failure])

    def test_checkouts_share_names_but_not_different_content(self):
        start, stamps = Path.cwd(), []
        self.addCleanup(os.chdir, start)
        with TemporaryDirectory() as tmp:
            for checkout, text in (("a", "1"), ("b", "1"), ("c", "2")):
                folder = Path(tmp).resolve() / checkout
                folder.mkdir()
                (folder / "Total.swift").write_text(text)
                os.chdir(folder)
                stamps.append((suite.stamp([folder / "Total.swift"]), suite.copy_of("App", folder / "Total.swift")))
            os.chdir(start)
        self.assertEqual(stamps[0], stamps[1])
        self.assertNotEqual(stamps[0][0], stamps[2][0])
        self.assertEqual(stamps[0][1], stamps[2][1])
        self.assertEqual(suite.readable(f"{stamps[0][1]}:3: error"), "Total.swift:3: error")

    def test_one_build_of_a_module_at_a_time(self):
        """The compiler stores the path of the build folder, so a second folder would start from zero."""
        with TemporaryDirectory() as tmp, mock.patch.object(suite, "CACHE", Path(tmp)):
            order = []

            def build(name):
                with suite.turn("App"):
                    order.append(name)
                    suite.time.sleep(0.1)
                    order.append(name)
            with suite.ThreadPoolExecutor(2) as pool:
                list(pool.map(build, "ab"))
            self.assertEqual(order[0], order[1])
            self.assertEqual(order[2], order[3])

    def build(self, graph, name, tests=None):
        def compile_source(*args, cwd=None, **options):
            if args[0] == "swiftc":
                path = (cwd / "files").read_text().splitlines()[0].strip("'")
                (cwd / f"{name}.swiftmodule").write_text((cwd / path).read_text())
            elif args[:2] == ("cp", "-cRp"):
                suite.shutil.copy(args[2], args[-1])

        with mock.patch.object(suite.subprocess, "check_output", return_value="/tools"), mock.patch.object(suite.resource, "setrlimit"), \
                mock.patch.object(suite, "call", side_effect=compile_source):
            builder = suite.Builder(graph, tests or {}, {})
            with builder.uses:
                return builder.build(name)

    def test_cache_tracks_the_compiled_source_and_the_framework_revision(self):
        with TemporaryDirectory(dir=Path.cwd()) as tmp, mock.patch.object(suite, "CACHE", Path(tmp) / "cache"):
            source = Path(tmp) / "Total.swift"
            original = "import Vendor\nlet total = 1"
            source.write_text(original)
            graph = mock.Mock(targets={"Store": suite.Target("Store", source.parent, {"sources": [source.name]}, "local")})

            def build(revision):
                graph.binaries = {"Vendor": Path(tmp) / revision / "ios-arm64-maccatalyst/Vendor.framework"}
                return self.build(graph, "Store")

            lock = suite.turn

            def edit_while_waiting(name):
                source.write_text(original.replace("1", "2"))
                return lock(name)

            with mock.patch.object(suite, "turn", side_effect=edit_while_waiting):
                first = build("v1")
            source.write_text(original)
            self.assertEqual(build("v1"), first)
            self.assertEqual((first / "Store.swiftmodule").read_text(), original)
            self.assertNotEqual(build("v2"), first)

    def test_edit_while_waiting_does_not_cache_the_wrong_bundle(self):
        with TemporaryDirectory(dir=Path.cwd()) as tmp, mock.patch.object(suite, "CACHE", Path(tmp) / "cache"):
            order = Path(tmp) / "order.json"
            order.write_text("963")
            (Path(tmp) / "Fixture.swift").touch()
            manifest = {"sources": ["Fixture.swift"], "resources": [{"path": order.name}]}
            graph = mock.Mock(targets={suite.FIXTURES: suite.Target(suite.FIXTURES, Path(tmp), manifest, "local")})
            lock = suite.turn

            def edit(name):
                order.write_text("964")
                return lock(name)

            with mock.patch.object(suite, "turn", side_effect=edit), self.assertRaises(suite.Unsupported):
                self.build(graph, suite.FIXTURES)
            order.write_text("963")
            self.assertEqual((self.build(graph, suite.FIXTURES) / "bundle/order.json").read_text(), "963")

    def test_comparison_rejects_an_edit_to_an_unselected_helper(self):
        for target in ("NetworkingTests", "TestKit", "YosemiteTestHelpers"):
            with self.subTest(target=target):
                self.check_helper_edit(target)

    def check_helper_edit(self, target):
        with TemporaryDirectory(dir=Path.cwd()) as tmp, mock.patch.object(suite, "CACHE", Path(tmp) / "cache"):
            root = Path(tmp) / target
            root.mkdir()
            test, helper = root / "LoginTests.swift", root / "MockURLSession.swift"
            test.write_text("import Testing\nstruct LoginTests { @Test func login() { #expect(MockURLSession.code == 403) } }")
            helper.write_text("struct MockURLSession { static let code = 403 }")
            graph = mock.Mock(targets={root.name: suite.Target(root.name, root, {}, "local")}, binaries={})
            graph.borrowed.return_value = False
            tests = {test: test.read_text()}
            self.build(graph, root.name, tests)
            helper.write_text("struct MockURLSession { static let code = 404 }")
            with self.assertRaises(suite.Unsupported):
                self.build(graph, root.name, tests)

    def test_a_run_that_stops_quietly_is_invalid(self):
        log = "Test Case '-[M.A one]' started.\nTest Case '-[M.A one]' passed (0.1 seconds).\nTest Case '-[M.A two]' started.\n"
        with self.assertRaisesRegex(suite.Unsupported, "ended before"):
            suite.results(log, 0)
        self.assertEqual(suite.results(log + "Test Case '-[M.A two]' skipped (0.1 seconds).\n", 0), {"M.A one": True})
        log = 'Test "Title" started.\nTest "Title" recorded an issue at T.swift:1:5: Expectation failed: (title → "Sync started") == "Done"\nTest "Title" failed after 0.1 seconds with 1 issue.\n'
        self.assertEqual(suite.results(log, 1), {'"Title"': False})

    def test_a_run_that_hangs_names_the_running_test(self):
        output, status = suite.finish(["/bin/sh", "-c", "echo \"Test Case '-[A one]' started.\"; exec sleep 9"], None, limit=1)
        self.assertEqual(suite.results(output, status), {"A one": False})
        self.assertIn("no result after 1 seconds", output)

    def test_tests_reach_only_this_mac(self):
        # 192.0.2.1 is reserved for documentation, so this check never reaches a real server.
        script = ("import socket\nserver = socket.create_server(('127.0.0.1', 0))\nsocket.create_connection(server.getsockname(), 1)\nprint('local')\n"
                  "try: socket.create_connection(('192.0.2.1', 80), 1)\nexcept PermissionError: print('closed')")
        output, status = suite.finish([*suite.OFFLINE, sys.executable, "-c", script], None)
        self.assertEqual((output, status), ("local\nclosed\n", 0))

    def test_pruning_preserves_modules_in_use(self):
        with TemporaryDirectory() as tmp:
            module = Path(tmp) / "Hardware-1"
            module.mkdir()
            (module / "deps.json").write_text("[]")
            with suite.hold(module):
                suite.discard(module)
                self.assertTrue(module.exists())
            suite.discard(module)
            self.assertFalse(module.exists())

    def test_low_disk_space_blocks_a_build_unless_cleanup_frees_enough(self):
        disk = mock.Mock(free=999_999_999)
        with mock.patch.object(suite.shutil, "disk_usage", return_value=disk):
            with self.assertRaises(suite.Unsupported):
                suite.room()
            suite.room(lambda: setattr(disk, "free", 10 ** 9))

    def test_crash_reports_tests_that_did_not_run(self):
        report = suite.stop("Selected 3 tests", -signal.SIGABRT, {"one": False})
        self.assertIn("SIGABRT", report)
        self.assertIn("2 later tests did not run", report)

    def check_base(self, *runs, old=None, fixed=()):
        with mock.patch("sys.argv", ["suite.py", TEST, "--base", "HEAD"]), \
                mock.patch.object(suite, "old_sources", return_value=old), \
                mock.patch.object(suite, "changed", return_value=fixed), \
                mock.patch.object(suite, "Graph"), mock.patch.object(suite, "run", side_effect=runs):
            return suite.main()

    def test_base_needs_a_matching_failure_and_a_passing_edit(self):
        passed, failed = ({"tax": True}, ""), ({"tax": False}, "")
        old = {Path("Amount.swift"): "let tax = 1"}
        with mock.patch("builtins.print") as output:
            self.assertEqual(self.check_base(passed, failed, old=old), 0)
            output.assert_any_call("Failed before and passed after: tax")
            self.assertEqual(self.check_base(passed, passed, old=old), 1)
            self.assertEqual(self.check_base(failed, old=old), 1)
            self.assertEqual(self.check_base(passed, old={}), 1)
            self.assertEqual(self.check_base(passed, old=old, fixed=["Order.xib"]), 1)
            with self.assertRaises(suite.Unsupported):
                self.check_base(passed, ({"other": False}, ""), old=old)

    def test_base_rejects_an_edit_to_a_selected_test(self):
        test = Path(TEST)
        with mock.patch.object(suite, "Builder"), self.assertRaisesRegex(suite.Unsupported, "changed between runs"):
            suite.run(None, {test: test.read_text() + "\n// Edit"}, confirm=True)

    def test_a_partial_revert_must_break_a_test_without_editing_the_checkout(self):
        with TemporaryDirectory() as tmp, mock.patch("builtins.print") as output:
            path = Path(tmp) / "Amount.swift"
            edit = "let tax = 2\nlet fee = 0\nfunc added() {}\n"
            path.write_text(edit)
            old = {path: "let tax = 1\nlet fee = 0\n"}
            passed = ({"tax": True}, "")
            error = suite.CompileError("error: missing added()")
            self.assertEqual(self.check_base(passed, error, ({"tax": False}, ""), old=old), 0)
            output.assert_any_call(f"With only {path}:1 undone, these fail: tax")
            timeout = ({"tax": False}, "Fatal error: no result after 60 seconds")
            with self.assertRaises(suite.Unsupported):
                self.check_base(passed, error, timeout, error, old=old)
            self.assertEqual(path.read_text(), edit)
