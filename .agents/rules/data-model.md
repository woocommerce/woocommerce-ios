---
paths:
  - "Modules/Sources/Storage/**"
  - "Modules/Tests/StorageTests/**"
---

# Core Data model changes

Any change to entities or attributes in `Modules/Sources/Storage/Resources/WooCommerce.xcdatamodeld` needs all of these:

1. A new model version: copy the current model, increment the number, change only the copy, and set `_XCCurrentVersionName` in `.xccurrentversion` to it. Without that last step the app keeps running the old model.
2. An entry at the top of `Modules/Sources/Storage/Model/MIGRATIONS.md` in its existing format (`## Model NNN (Release X.X.X.X)`, then `- @username YYYY-MM-DD` and the changes).
3. A migration test in `Modules/Tests/StorageTests/CoreData/MigrationTests.swift`, like the existing ones: insert data in the old version, check that the new attribute or entity is absent, migrate, check that it exists with the right default, and check that new values save.
4. Updated `@NSManaged` properties in the entity's `+CoreDataProperties.swift`.
5. Codegen, if the model conforms to `GeneratedCopiable` or `GeneratedFakeable`.
