---
name: pr
description: Create a pull request following WooCommerce iOS conventions
user-invocable: true
allowed-tools: "Bash, Read, Grep, Glob"
---

Create the PR from a feature branch, never from `trunk`.

Danger flags a non-test diff over 300 lines. Check it against the PR's base (`trunk`, or the branch below in a stack), and suggest a split if it is over:
```bash
git diff <base>...HEAD --stat -- . ':!*Tests/*'
```

Write the description from the diff in the `.github/PULL_REQUEST_TEMPLATE.md` sections: the problem, the fix and how it was verified. Keep progress notes, setup issues and unfinished work out. Reference Linear issues by ID only (`WOOMOB-2485`), never by `linear.app` URL, because Linear is internal. For a user-facing or notable internal change, add or ask about a `RELEASE-NOTES.txt` entry.

```bash
git push -u origin HEAD
# Stacked PR: use --base <branch of the PR below>.
gh pr create --base trunk --title "<concise title>" --body "$(cat <<'EOF'
## Description
<why and what>

## Test Steps
<how to test>

## Screenshots
N/A

---
- [ ] I have considered if this change warrants user-facing release notes and have added them to `RELEASE-NOTES.txt` if necessary.
EOF
)"
```

Non-draft PRs need labels and a milestone; the `milestone-not-required` or `status: feature-flagged` label waives the milestone, and Danger asks for one only on PRs into `trunk` or a release branch. Add all labels in one `gh pr edit <number> --add-label "<a>" --add-label "<b>"` call, inferred from the diff and branch name:
- One type: `type: bug`, `type: crash`, `type: enhancement`, `type: task`, `type: technical debt` or `type: documentation`.
- One `feature: *` label for the changed area if one fits (`gh label list --search "feature:" --limit 200`). Ask the user if unsure.
- `priority: *` if known, any `category: *` that applies, and `status: feature-flagged` for flagged work.

Milestone: list open ones with `gh api repos/woocommerce/woocommerce-ios/milestones --jq '.[] | "\(.title)\t\(.description)"'`; each description has a `Code Freeze:` date. For `trunk`, pick the earliest milestone whose code freeze has not passed. For a `release/X.Y` base, use milestone `X.Y`. Apply with `gh pr edit <number> --milestone "<title>"`.

For a stacked PR, link the stack from the bottom PR to the top so reviewers see every layer: `gh stack link <bottom-pr> ... <this-pr>` (one-time `gh extension install github/gh-stack`). To add a PR to an existing stack, pass the stack number first: `gh stack link <stack-number> <new-pr>`. Linking does not push, rebase or change bases. Other `gh stack` commands such as `sync` rebase and force-push, so use them only when the PR author agrees.

Report the PR URL, and the stack URL for a stacked PR.
