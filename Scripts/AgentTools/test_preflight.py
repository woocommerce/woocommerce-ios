import os
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from preflight import changes, copies, git, missing_cases, reminders, violations

APP = "WooCommerce/Classes/Example.swift"
TEST = "Modules/Tests/ExampleTests/Example.swift"
BAD = [
    (APP, "", "import Networking"),
    (APP, "", "import Storage"),
    (APP, "", "import struct Networking.Order"),
    (APP, "", "#if FLAG\n@_exported import class Storage.Product\n#endif"),
    (APP, "", "import /* why */ Networking"),
    (APP, "", "import Foundation; import Storage"),
    (APP, "import enum Storage.Old", "import enum Storage.New"),
    (TEST, "", "final class Example: XCTestCase {}"),
    (TEST, "", "class Example:\n  XCTest.XCTestCase {}"),
    (TEST, "", "class Example: /* why */ XCTestCase {}"),
]
GOOD = [
    (APP, "", "import Yosemite"),
    (APP, "", "import NetworkingCore"),
    (APP, "", 'let text = """\nimport Storage\n"""'),
    (APP, "", "/*\nimport Networking\n*/"),
    (APP, "import Networking", "// Existing\nimport Networking"),
    (TEST, "", "import XCTest\nstruct Mock {}"),
    (TEST, "", "import Testing\n@Test func test_it() {}"),
    (TEST, "", "// class Example: XCTestCase {}"),
]


class PreflightTests(unittest.TestCase):
    def repository(self):
        folder = TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.addCleanup(os.chdir, Path.cwd())
        os.chdir(folder.name)
        git("init", "-q")

    def commit(self):
        git("add", ".")
        git("-c", "user.name=Test", "-c", "user.email=test@example.invalid",
            "-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null", "commit", "-qm", "Base")

    def test_copied_code_and_texts(self):
        body = "".join(f"    label.step{n} = value.step{n}\n" for n in range(1, 8))
        footer = f"import UIKit\n\nfunc footer() {{\n{body}}}\n"
        text = 'let done = NSLocalizedString("orders.sync.done", value: "All orders are up to date", comment: "")\n'
        self.repository()
        files = {name: Path(folder) / f"{name}.swift" for name, folder in [
            ("Footer", "WooCommerce/Classes"), ("Header", "WooCommerce/Classes/Order list"), ("Moved", "Modules/Sources/Orders"),
            ("FooterTests", "Modules/Tests/OrdersTests"), ("HeaderTests", "Modules/Tests/OrdersTests")]}
        for path in files.values():
            path.parent.mkdir(parents=True, exist_ok=True)
        files["Footer"].write_text(footer + text)
        files["FooterTests"].write_text(footer)
        self.commit()
        found = lambda: [(place, reason.split(". ")[0]) for place, reason in copies("HEAD")]
        self.assertEqual(found(), [])

        # A few equal lines are normal in tests. A plural can have the text of the singular in the same file.
        files["HeaderTests"].write_text(footer)
        files["Header"].write_text("// Header\n" + footer.replace("footer", "header").replace("    ", "\t") + text.replace("sync", "header")
                                   + text.replace("sync", "header.plural"))
        text_line = files["Header"].read_text()[:files["Header"].read_text().index("value: ")].count("\n") + 1
        self.assertEqual(found(), [(f"{files['Header']}:5", f"This code is also at {files['Footer']}:4"),
                                   (f"{files['Header']}:{text_line}", f'The same text already has the key "orders.sync.done" in {files["Footer"]}')])

        # Code that moves has no copy.
        files["Header"].unlink()
        files["Moved"].write_text(footer + text)
        self.assertEqual(len(found()), 2)
        files["Footer"].unlink()
        self.assertEqual(found(), [])

        # Two copies in one new file are one finding.
        files["Moved"].write_text(footer + footer.replace("footer", "header"))
        self.assertEqual(found(), [(f"{files['Moved']}:4", f"This code is also at {files['Moved']}:15")])

    def test_new_enum_case_in_another_module(self):
        self.repository()
        model = Path("Modules/Sources/Orders/Shipping.swift")
        caller = Path("WooCommerce/Classes/Order row.swift")
        model.parent.mkdir(parents=True)
        caller.parent.mkdir(parents=True)
        model.write_text("enum Shipping { case parcel(Int), pickup }")
        source = """
        func label(for state: Shipping) {
            switch state { case let .parcel(id): print(id); case .pickup: break }
        }
        func partial(_ state: Shipping) {
            switch state { case .pickup: break; default: break }
        }
        func dispatch(_ action: Any) {
            guard let action = action as? Shipping else { return }
            switch action { case .parcel, .pickup: break }
        }
        func other(_ state: Delivery) {
            switch state { case .pickup, .parcel: break }
        }
        """
        caller.write_text(source)
        self.commit()
        model.write_text("enum Shipping { case parcel(Int), pickup, digital }")
        caller.write_text(source.replace(".pickup: break", ".pickup, .digital: break"))
        self.assertEqual(list(missing_cases(changes("HEAD"))), [])
        expected = [(str(caller), f"Check {name} for new Shipping cases: digital.") for name in ("label", "dispatch")]
        caller.write_text(source)
        self.assertEqual(list(missing_cases(changes("HEAD"))), expected)

    def test_reminders_for_voiceover_and_retry_notices(self):
        order = "view.accessibilityElements = [field]\nUIAccessibility.post(notification: .screenChanged, argument: field)\n"
        self.assertEqual([path for path, _ in reminders([("Login.swift", order, order + "rows = []\n")])], ["Login.swift:1", "Login.swift:2"])
        self.assertEqual(list(reminders([("Login.swift", "", "UIAccessibility.post(notification: .screenChanged, argument: nil)\n")])), [])
        notice = "let notice = Notice(title: title,\n    actionTitle: Localization.retry) {\n    reload()\n}\n"
        self.assertEqual([path for path, _ in reminders([("Refund.swift", "", notice)])], ["Refund.swift:1"])
        self.assertEqual(list(reminders([("Refund.swift", notice, notice + "// More\n")])), [])
        self.assertEqual(list(reminders([("Refund.swift", "", "let notice = Notice(title: saved)\n")])), [])

    def test_reminder_for_new_rounding(self):
        for line in ("NSDecimalRound(&result, &value, 2, .plain)\n", "let tax = share.rounded(.plain, scale: 2)\n"):
            self.assertEqual([path for path, _ in reminders([("Refund.swift", "", line)])], ["Refund.swift:1"])
            self.assertEqual(list(reminders([("Refund.swift", line, line + "// More\n")])), [])
        self.assertEqual(list(reminders([("Card.swift", "", "let width = size.width.rounded(.up)\n")])), [])

    def test_reminder_for_a_failure_that_is_only_logged(self):
        path = "WooCommerce/Classes/Orders.swift"
        silent = """func refresh() async {
    do {
        orders = try await load()
    } catch {
        DDLogError("Error loading orders: \\(error)")
    }
}
"""
        old_api = """load { result in
    switch result {
    case .success(let orders): show(orders)
    case .failure(let error):
        // The old rows stay.
        DDLogError("Error loading orders: \\(error)")
    }
}
"""
        self.assertEqual([line for line, _ in reminders([(path, "", silent)])], [f"{path}:4"])
        self.assertEqual([line for line, _ in reminders([(path, "", old_api)])], [f"{path}:4"])
        shown = silent.replace("DDLogError", "loadingError = error\n        DDLogError")
        for name, before, after in [(path, "", shown),
                                    (path, silent, silent.replace("    ", "        ")),
                                    (path, "", silent.replace("orders = try await load", "try results.performFetch")),
                                    ("Modules/Sources/Networking/Remote.swift", "", silent)]:
            self.assertEqual(list(reminders([(name, before, after)])), [])

    def test_new_imports_and_xctest_suites(self):
        files = [(path.replace("Example.swift", f"{i}.swift"), old, new) for i, (path, old, new) in enumerate(BAD + GOOD)]
        self.assertEqual([path for path, _ in violations(files)], [path for path, _, _ in files[:len(BAD)]])
