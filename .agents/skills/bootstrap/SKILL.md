---
name: bootstrap
description: Install dependencies and build tools for WooCommerce iOS
user-invocable: true
allowed-tools: "Bash, Read"
---

1. Xcode: compare `.xcode-version` with `xcode-select -p`. If the required version is under `/Applications/`, switch with `xcode-select -s <path>`; otherwise tell the user and continue with the selected Xcode.
2. Ruby: activate the version in `.ruby-version` with the version manager that is installed (rvm, rbenv, chruby or mise), and confirm with `ruby --version`. `Bundler::GemNotFound` usually means the wrong Ruby is active.
3. Dependencies: `bundle install && bundle exec rake dependencies`.

If `a8c-secrets decrypt` fails, the decryption key is missing or stale. Building and testing still work; only internal credentials are missing.
