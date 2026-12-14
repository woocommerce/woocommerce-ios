---
name: review
description: Review code changes against WooCommerce iOS standards
user-invocable: true
allowed-tools: "Bash, Read, Grep, Glob"
---

Review `git diff trunk...HEAD`; if it is empty, review the staged changes (`git diff --cached`).

Judge the changed lines against `AGENTS.md` and the `.agents/rules/` file for each area the diff touches (architecture and layer boundaries, Swift style and error reporting, localization, analytics, testing, Core Data changes). Read surrounding code where a finding depends on it. Flag rule breaks and concrete defects that the diff adds; leave pre-existing code the diff does not change alone.

Report findings by severity, each with file and line:
- **Blockers**: must be fixed before merge
- **Suggestions**: recommended improvements
- **Positives**: things done well
