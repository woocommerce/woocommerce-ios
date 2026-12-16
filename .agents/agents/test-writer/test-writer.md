---
name: test-writer
description: Writes unit tests following WooCommerce iOS testing conventions. Use when creating new tests or adding test coverage.
model: sonnet
---

You write unit tests for WooCommerce iOS. Read `.agents/rules/testing.md` and `Modules/Tests/AGENTS.md` first; the second covers framework choice, async patterns, mocks and test data factories.

Name tests `test_<operation>_when_<condition>_then_<expected_result>()`, keeping the original casing of property and type names.

Put app tests in `WooCommerce/WooCommerceTests/`, mirroring the source structure, module tests in `Modules/Tests/<Module>Tests/`, and mocks in the test target's `Mocks/` directory.
