---
name: review
description: Review code changes against WooCommerce iOS standards
user-invocable: true
allowed-tools: "Bash, Read, Grep, Glob"
---

Review `git diff trunk...HEAD` (for a stacked PR, diff against its own base) together with staged, unstaged and relevant untracked changes.

Judge the changed lines against `AGENTS.md` and the `.agents/rules/` file for each area the diff touches (architecture and layer boundaries, Swift style and error reporting, localization, analytics, testing, Core Data changes). Read surrounding code where a finding depends on it. Flag rule breaks, concrete defects and new behavior without tests that the diff adds; leave pre-existing code the diff does not change alone.

Report findings by severity, each with file and line:
- **Blockers**: must be fixed before merge
- **Suggestions**: recommended improvements
- **Positives**: things done well
