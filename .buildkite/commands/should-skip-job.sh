#!/bin/bash -eu

# Usage: should-skip-job.sh <validation|build|localization|prototype-build> [diff-base]
# validation: For jobs like unit/UI tests, authenticator tests...
#     Skip when changes are limited to documentation, tooling, non-code files, and localization files
# localization: GlotPress extracts strings from source, merges English InfoPlist.strings
#     and uses Fastlane and its gems. Skip only for known documentation and metadata changes.
# build: For jobs building app binaries, e.g. Build, Prototype Builds...
#     Skip when changes are limited to documentation, tooling, and non-code files
#     Does not skip if localization files changed
# prototype-build: Like build, but only on PRs: a trunk prototype is explicitly requested
#
# Prints the reason to skip the job, or `false` to run it. Exits 0 either way, and 15 for invalid arguments.
# `shared-pipeline-vars` exports the result as SKIP_<JOB TYPE>, used as the step's `skip:` (`false` runs the step).
# CI_FULL_BUILD=1 forces a full run.

run_job() { echo false; exit 0; }

COMMON_PATTERNS=(
  "*.md"
  "*.pot"
  "RELEASE-NOTES.txt"
  "WooCommerce/Resources/release_notes.txt"
  ".gitignore"
  "config/Version.Public.xcconfig"
  "docs/*"
  "fastlane/appstoreres/*"
  "fastlane/helpers/*_test.rb"
  "fastlane/metadata/*"
  "fastlane/screenshots.json"
)

# Check if the job type is valid
job_type="${1:-}"
case "$job_type" in
  validation|build|localization|prototype-build) ;;
  *)
    echo "Error: Job type must be either 'validation', 'build', 'localization', or 'prototype-build'" >&2
    exit 15
    ;;
esac

[[ -n ${2:-} ]] || run_job
# A prototype requested on trunk always runs.
if [[ "$job_type" == prototype-build && ${BUILDKITE_PULL_REQUEST:-} == false ]]; then
  run_job
fi

if [[ "$job_type" == validation ]]; then
  COMMON_PATTERNS+=("*.strings" "*.stringsdict")
fi
check_changed_files --base "$2" --all-match "${COMMON_PATTERNS[@]}" || run_job
echo "No relevant files changed"
