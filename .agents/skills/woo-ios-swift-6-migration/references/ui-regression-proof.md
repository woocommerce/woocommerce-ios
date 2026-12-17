# UI regression evidence

For migration changes that affect geometry, presentation, animation or visible timing.

Identify every reader of the changed value and its presentation path (sheet, full-screen cover, modal, root content). Build the base in a separate checkout with its own build data, so current edits stay untouched. Capture both builds on the same simulator with matching orientation, window size, locale, accessibility settings, store data and navigation, after animations finish, on each device size and resized window the change affects. Use the repository verification, snapshot, mock and auto-login workflows; keep credentials out of commits and captures.

Compare full-resolution images with a diff tool, inspect changed regions, and report thresholds and excluded regions. For timing or cancellation changes, also test the interaction sequence: a screenshot cannot prove execution order.

Reset only test state created for this task. Get authorization before you change store security, delete the app or reset the keychain. If captures cannot be repeated or matched, report the comparison as inconclusive.
