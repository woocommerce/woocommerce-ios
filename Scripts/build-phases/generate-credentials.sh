#!/usr/bin/env bash

set -euo pipefail

if [[ $ACTION == 'indexbuild' ]]; then
  echo "ℹ️: Skipping code generation in 'indexbuild' build. See https://github.com/mac-cain13/R.swift/issues/719#issuecomment-937733804 for more info."
  exit 0
fi

SCRIPT_PATH=${SOURCE_ROOT}/Credentials/replace_secrets.rb
CREDS_INPUT_PATH=${SOURCE_ROOT}/Credentials/ApiCredentials.tpl
CREDS_TEMPLATE_PATH=${SOURCE_ROOT}/Credentials/Templates/ApiCredentials-Template.swift
# Assumes the default a8c-secrets workspace; the directory name must match `.a8c-secrets/repo-id`.
SECRETS_PATH="${HOME}/.a8c-secrets/woocommerce-ios@github.com@woocommerce/woo_app_credentials.json"

## Collect output paths from the per-target build phase's `outputPaths`.
## Xcode exposes them as SCRIPT_OUTPUT_FILE_N (with SCRIPT_OUTPUT_FILE_COUNT).
##
if [[ -z "${SCRIPT_OUTPUT_FILE_COUNT:-}" || "${SCRIPT_OUTPUT_FILE_COUNT}" -lt 1 ]]; then
    echo "error: generate-credentials.sh expects at least one output file declared via the build phase's outputPaths." >&2
    exit 1
fi

OUTPUT_PATHS=()
for (( i=0; i<SCRIPT_OUTPUT_FILE_COUNT; i++ )); do
    var="SCRIPT_OUTPUT_FILE_${i}"
    OUTPUT_PATHS+=("${!var}")
    mkdir -p "$(dirname "${!var}")"
done

## Validate Secrets!
##
if [ ! -f "$SECRETS_PATH" ]; then

    echo "warning: Could not find secrets at $SECRETS_PATH. This is likely due to the secrets folder being missing. Falling back to templated secrets. If you are an internal contributor, install a8c-secrets from https://github.com/Automattic/a8c-secrets, follow its set up instructions, then run \`a8c-secrets decrypt\`"

    echo ">> Using Templated Secrets"

    for OUTPUT_PATH in "${OUTPUT_PATHS[@]}"; do
        if [ ! -f "${OUTPUT_PATH}" ]; then
            echo ">> Creating Credentials File from Template: ${CREDS_TEMPLATE_PATH} -> ${OUTPUT_PATH}"
            cp "${CREDS_TEMPLATE_PATH}" "${OUTPUT_PATH}"
        fi
    done

else

    echo ">> Loading Secrets ${SECRETS_PATH}"

    # `rbenv exec` picks the Ruby from `.ruby-version`, whatever shell or PATH Xcode uses.
    # Do not run `rbenv rehash` here: it takes a global lock, so it fails when targets or worktrees build in parallel.
    RUBY=(ruby)
    if which rbenv; then
      RUBY=(rbenv exec ruby)
    fi

    for OUTPUT_PATH in "${OUTPUT_PATHS[@]}"; do
        echo ">> Generating Credentials ${OUTPUT_PATH}"
        "${RUBY[@]}" "${SCRIPT_PATH}" -i "${CREDS_INPUT_PATH}" -s "${SECRETS_PATH}" > "${OUTPUT_PATH}"
    done

fi
