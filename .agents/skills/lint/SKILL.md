---
name: lint
description: Run SwiftLint on the WooCommerce iOS project
user-invocable: true
allowed-tools: "Bash, Read"
argument-hint: "[--fix]"
---

Check with `bundle exec rake lint`. If $ARGUMENTS asks to fix or autocorrect, run `bundle exec rake lint:autocorrect`, then suggest manual fixes for the remaining violations.

Report the error and warning counts, then the violations grouped by rule, with file and line for errors.
