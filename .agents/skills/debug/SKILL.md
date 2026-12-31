---
name: debug
description: Debug a failing test or build error in WooCommerce iOS
user-invocable: true
allowed-tools: "Bash, Read, Grep, Glob"
argument-hint: "[test class/method or error description]"
---

Reproduce first and keep the full log: `/build` for a build failure, `/test <Target>/<Class>/<method>` for a test failure. Read the errors only after the command finishes, and check its exit status.

Causes specific to this codebase:

- Missing module: a target dependency is missing in `Modules/Package.swift`.
- `Cannot find type` for `copy()` or `.fake()`: generated code is stale; run `bundle exec rake generate`.
- Type mismatch after a Networking model change: the Yosemite and Storage mapping need the same change.
- Ambiguous reference: the same type name exists in Networking and Storage; qualify it.
- Core Data model errors: check the current version in `Modules/Sources/Storage/Resources/WooCommerce.xcdatamodeld` and `.agents/rules/data-model.md`.
- Flaky Core Data or async test failures: see `.agents/rules/testing.md` (`performAndSave`, `@MainActor` on async XCTest methods).
