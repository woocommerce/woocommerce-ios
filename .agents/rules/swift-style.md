---
paths:
  - "**/*.swift"
---

# Swift style

SwiftLint (`.swiftlint.yml`, opt-in rules) enforces formatting such as line length, parentheses and whitespace; run lint instead of checking by hand. The rules below need judgment. Examples: `docs/coding-style-guide.md`.

## Errors and crashes

- `DDLog*` writes only to local logs: the Xcode console and the files in Settings → Help → Application Logs, which are attached to support requests and crash reports. It does not create a Sentry issue, so a `DDLogError` alone cannot be searched or alerted on in production.
- Report production-relevant errors with `ServiceLocator.crashLogging.logError(_:userInfo:level:)` or `logMessage(_:properties:level:)`. Do not swallow errors, and do not use `try?` to hide a failure; use `do`/`catch`.
- Crash only on a genuinely unrecoverable or corrupted state. Every `fatalError`, `preconditionFailure` or `assertionFailure` you add or change needs a comment before it that says why crashing is better than recovering; the message says what broke, not why. To report and terminate, use `crashLogging.logFatalErrorAndExit(_:userInfo:)` instead of a bare `fatalError`.
- Existing uncommented crash sites are not a precedent, and fixing them is out of scope for unrelated PRs. A crash site that a diff only moves, unchanged, does not count as added or changed. The `required init?(coder:)` boilerplate is exempt.

## Other

- In `AlamofireNetwork` and `WordPressOrgNetwork`, create the `Alamofire.Session` with `StreamableUploadSessionDelegate.makeSession`. A plain `SessionDelegate` traps in debug builds when a response arrives after its session is released, and the crash is reported against whichever test is running then.
- Use the narrowest access level that works, `private(set)` or `let` for state that others only read, and `final` for classes not designed for subclassing.
- No `as!` and no force unwrapping.
- A protocol for a single type ends in `Protocol` (`ProductsRemoteProtocol`). Capability protocols use `-able`, `-ible` or `-ing`.
- RTL: use `naturalContentHorizontalAlignment`, never `.left` or `.right` for `contentHorizontalAlignment`, and prefer `.natural` to `.left` for `textAlignment`. Where `.right` is necessary, handle RTL and suppress the SwiftLint warning.
