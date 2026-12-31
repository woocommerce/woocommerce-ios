---
paths:
  - "**/*.swift"
---

# Localization

Strings are translated in GlotPress, which extracts literal `NSLocalizedString` calls (see `docs/localization.md`).

- Use `NSLocalizedString("feature.screen.element", value: "Order Details", comment: "Context for translators")`: a unique reverse-DNS key with `value:` and `comment:`. Do not use the English text as the key.
- The key, value and comment must be string literals: no variables, no interpolation, no triple-quoted strings. Join long text with `+`. Do not use `LocalizedStringKey`.
- Use positional placeholders (`%1$@`, `%2$d`), describe each one in the comment, and fill them with `String(format:)` or `String.localizedStringWithFormat`.
- Localize displayed numbers too: `NumberFormatter.localizedString(from: NSNumber(value: count), number: .none)`.
- When you change a string's value, change its key too.
- Plurals: write separate singular and plural strings and choose between them in code.
- Group a type's strings in a nested `enum Localization`.
