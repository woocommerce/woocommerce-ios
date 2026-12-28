"""Find new app dependencies, XCTest suites and code that often needs a second look in the local change."""
import argparse
from collections import Counter
from functools import lru_cache
import json
from pathlib import Path
import re
import subprocess

HERE = Path(__file__).resolve().parent
APP, MODULES = "WooCommerce/Classes/", "Modules/Sources/"
VOICEOVER = re.compile(r"\baccessibilityElements = |notification: \.screenChanged, argument: (?!nil)")
ROUNDING = re.compile(r"\bNSDecimalRound\(|\.rounded\(\.\w+, scale:|\.rounding\(accordingToBehavior")
FAILURE = re.compile(r"^([ \t]*)(?:\}[ \t]*catch\b[^\n{]*\{|case (?:let )?\.failure\b[^\n]*:)[ \t]*\n", re.M)
LOG = re.compile(r"DDLog\w+\(|\S*[lL]ogError\(")
NO_EFFECT = re.compile(LOG.pattern + r"|//|\}|return$|guard !Task\.isCancelled else \{")
RETRY = re.compile(r"[^\n]*\bNotice\((?:[^\n]*\n){0,7}?[^\n]*[rR]etry[^\n]*")
FILLER = re.compile(r"[\W_]*|import .*|//.*|/?\*.*|[@#]\w+.*|(?:\} )?else \{|return|break|default:|do \{|defer \{")
OTHER_CODE = re.compile(r"\.generated\.swift$|^Modules/Sources/Fakes/|^(?!Modules/(?:Sources|Tests)/|WooCommerce/)")
LITERAL = r'"(?:[^"\\\n]|\\.)*"'
TEXT = re.compile(rf"NSLocalizedString\(\s*({LITERAL}),\s*(?:bundle: [^,]+,\s*)?value:\s*({LITERAL}(?:\s*\+\s*{LITERAL})*)")


def git(*args):
    return subprocess.check_output(["git", *args]).decode()


def changes(base):
    """Each changed Swift file that still exists: path, old source, new source. The old source is empty for a new file."""
    fields = iter(git("diff", "--name-status", "-z", "--find-renames", "--diff-filter=d", base, "--", "*.swift").split("\0")[:-1])
    pairs = [(None, path) for path in git("ls-files", "-z", "--others", "--exclude-standard", "--", "*.swift").split("\0")[:-1]]
    for status in fields:
        path = next(fields)
        pairs.append((None, path) if status == "A" else (path, next(fields)) if status.startswith("R") else (path, path))
    return [(new, git("show", f"{base}:{old}") if old else "", Path(new).read_text()) for old, new in pairs if not Path(new).is_symlink()]


def is_test(path):
    parts = path.split("/")
    return path.startswith("WooCommerce/WooCommerceTests/") or (path.startswith("Modules/Tests/") and parts[2].endswith("Tests"))


def parse(sources, *options):
    if not sources:
        return []
    host = Path(subprocess.check_output(["xcrun", "--find", "swiftc"], text=True).strip()).parents[1] / "lib/swift/host"
    return json.loads(subprocess.check_output(["swift", "-I", host, "-L", host, HERE / "boundaries.swift", *options], input=json.dumps(sources), text=True))


def violations(files):
    files = [f for f in files if f[0].startswith(APP) or (is_test(f[0]) and not f[1])]
    parsed = iter(parse([source for _, before, after in files for source in (before, after)]))
    for path, _, _ in files:
        before, after = next(parsed), next(parsed)
        if path.startswith(APP):
            for dependency in sorted((Counter(after) - Counter(before)).keys() - {"XCTestCase"}):
                yield path, f"New import {dependency}. Access business logic through Yosemite."
        elif "XCTestCase" in after:
            yield path, "New XCTestCase. Use Swift Testing or document the framework limitation."


def reminders(files):
    """Code in a changed file that often needs a second look. The check cannot decide if it is right."""
    for path, before, after in files:
        known = set(before.splitlines())
        for number, line in enumerate(after.splitlines(), 1):
            if before and VOICEOVER.search(line):
                yield f"{path}:{number}", "This line sets the VoiceOver order or focus by hand. Check it for each view that you hide, add or move."
            if line not in known and ROUNDING.search(line):
                yield f"{path}:{number}", "This line rounds a decimal. If it is money, write two tests: one where the rounded parts add up to more than the total, and one where they add up to less. A full payment or refund must match the total in both. WooFoundation has Decimal.rounded(_:scale:)."
        for number in silent_failures(path, known, after):
            yield f"{path}:{number}", "This failure is only written to the log. If the screen can now show old, missing or too little data, show the failure and a visible way to retry."
        for notice in RETRY.finditer(after):
            if any(line not in known for line in notice.group().splitlines()):
                yield f"{path}:{after.count(chr(10), 0, notice.start()) + 1}", "This notice closes after a few seconds. If the user cannot continue without the retry, also put a visible retry on the screen itself. A second try on a selection change is not enough, because nobody can see it."


def silent_failures(path, known, after):
    """New failure handlers on a screen that only write to the log."""
    if not path.startswith((APP, "Modules/Sources/PointOfSale/")):
        return
    known = {line.strip() for line in known}
    for handler in FAILURE.finditer(after):
        body = []
        for line in after[handler.end():].splitlines():
            if line.strip() and len(line) - len(line.lstrip()) <= len(handler.group(1)):
                break
            body.append(line.strip())
        body = [line for line in body if line]
        # A results controller reads from the local storage. Its failure is a bug in the app, not something to retry.
        local = "performFetch" in "".join(after[:handler.start()].splitlines(True)[-8:])
        if (not local and any(map(LOG.match, body)) and all(map(NO_EFFECT.match, body))
                and any(line not in known for line in [handler.group().strip(), *body])):
            yield after.count("\n", 0, handler.start()) + 1


def missing_cases(files):
    """Switches that handle all old cases of a changed enum, but not a new one. SwiftSyntax does not know types, so this compares names."""
    files = [f for f in files if f[1] and "enum" in f[2]]
    parsed, additions = iter(parse([source for _, before, after in files for source in (before, after)], "--cases")), {}
    for before, after in zip(parsed, parsed):
        for name, old in before["declarations"].items():
            added = set(after["declarations"].get(name, [])) - set(old)
            if old and added:
                additions[name] = set(old), added
    if not additions:
        return
    names = [option for name in sorted(additions) for option in ("-e", name)]
    found = subprocess.run(["git", "grep", "-lzFw", "--untracked", *names, "--", MODULES + "*.swift", APP + "*.swift"], stdout=subprocess.PIPE, text=True).stdout
    paths = [path for path in found.split("\0") if path]
    for path, facts in zip(paths, parse([Path(path).read_text() for path in paths], "--cases")):
        for use in facts["consumers"]:
            old, added = additions.get(use["type"], (set(), set()))
            missing = added - set(use["cases"])
            if missing and old <= set(use["cases"]):
                yield path, f"Check {use['function']} for new {use['type']} cases: {', '.join(sorted(missing))}."


def added(base):
    """The numbers of the new lines in each changed Swift file."""
    lines, path, number = {}, None, 0
    options = "--unified=0", "--no-color", "--no-ext-diff", "--src-prefix=a/", "--dst-prefix=b/", "--find-renames"
    for line in git("-c", "core.quotepath=off", "diff", *options, base, "--", "*.swift").splitlines():
        if line.startswith("+++ "):
            path = line[6:].rstrip("\t")
        elif line.startswith("@@"):
            number = int(re.search(r"\+(\d+)", line)[1])
        elif line.startswith("+"):
            lines.setdefault(path, set()).add(number)
            number += 1
    for path in git("ls-files", "-z", "--others", "--exclude-standard", "--", "*.swift").split("\0")[:-1]:
        lines[path] = set(range(1, len(Path(path).read_text().splitlines()) + 1))
    return {path: numbers for path, numbers in lines.items() if not OTHER_CODE.search(path)}


def having(texts):
    """The Swift files that contain one of these texts."""
    found = subprocess.run(["git", "grep", "-lzF", "--untracked", "-f", "-", "--", "*.swift"], input="\n".join(texts), stdout=subprocess.PIPE, text=True).stdout
    return [path for path in found.split("\0")[:-1] if not OTHER_CODE.search(path)] if texts else []


def copies(base):
    """New code and texts that another place also has. Six lines in the app, fifteen in tests, where similar steps are normal."""
    new = added(base)
    load = lru_cache(None)(lambda path: Path(path).read_text())
    solid = lru_cache(None)(lambda path: [(n, line.strip()) for n, line in enumerate(load(path).splitlines(), 1) if not FILLER.fullmatch(line.strip())])
    test = lambda path: "Tests/" in path
    blocks = lambda path, size: (tuple(zip(*lines)) for lines in zip(*(solid(path)[i:] for i in range(size))))
    for size, kind in ((6, False), (15, True)):
        places, found = {}, {}
        for path, numbers in new.items():
            for lines, code in blocks(path, size) if test(path) == kind else ():
                if numbers.issuperset(lines):
                    places.setdefault(code, []).append((path, lines[0], lines[-1]))
        for path in having({max(code, key=len) for code in places}):
            present = {line.strip() for line in load(path).splitlines()}
            if test(path) != kind or not any(present.issuperset(code) for code in places):
                continue
            for lines, code in blocks(path, size):
                for place in places.get(code, ()):
                    if path != place[0] or not kind and (lines[0] > place[2] or lines[-1] < place[1]):
                        found.setdefault(place, (path, lines[0], lines[-1]))
        end, reported = ("", 0), set()
        for (path, first, last), (other, start, stop) in sorted(found.items()):
            joined = path == end[0] and first <= end[1]
            end = path, last
            # Two copies that are both new are one finding.
            if (path, first) in reported:
                continue
            reported.update((other, n) for n in range(start, stop + 1))
            if not joined:
                yield f"{path}:{first}", f"This code is also at {other}:{start}. Use one function, view or type for both, or say in the PR why they can differ."
    texts = {}
    for path, numbers in new.items():
        for call in TEXT.finditer(load(path)) if not test(path) else ():
            number = load(path).count("\n", 0, call.start(2)) + 1
            if number in numbers and len(re.findall(r"[A-Za-z]{2,}", re.sub(r"%\S+", "", call[2]))) > 2:
                texts.setdefault(call[2], (path, number))
    for path in having({text.splitlines()[0] for text in texts}):
        for call in TEXT.finditer(load(path)):
            # The singular and the plural of a text stand together in one file.
            if call[2] in texts and path != texts[call[2]][0] and not test(path):
                own, number = texts.pop(call[2])
                yield f"{own}:{number}", f"The same text already has the key {call[1]} in {path}. Use that string, so that nobody translates it twice."


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base", default="origin/trunk", help="Target branch, or parent of a stack layer")
    base = git("merge-base", "--", parser.parse_args().base, "HEAD").strip()
    changed = changes(base)
    production = [f for f in changed if f[0].startswith((APP, MODULES, "WooCommerce/WordPressAuthenticator/"))]
    errors, warnings = list(violations(changed)), [*missing_cases(production), *copies(base), *reminders(production)]
    for path, reason in errors + warnings:
        print(f"{path}: {reason}")
    print(f"{'FAIL' if errors else 'REVIEW' if warnings else 'PASS'} · Findings: {len(errors)} · Warnings: {len(warnings)}")
    raise SystemExit(bool(errors))
