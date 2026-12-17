#!/usr/bin/env bash
#
# Checks that the two values of the App are there. GitHub hands over a missing secret or variable as an empty text.
#
# Environment: CLIENT_ID, PRIVATE_KEY

set -euo pipefail

fail() { echo "::error::$*" >&2; exit 1; }

[[ -n "${CLIENT_ID-}" ]] || fail 'the organization variable RELEASE_APP_CLIENT_ID is empty or not available to this repository. Look at its repository access'
[[ -n "${PRIVATE_KEY-}" ]] || fail 'the secret RELEASE_APP_PRIVATE_KEY is empty. Is it available to this repository, and does the caller pass it by name?'
[[ "$PRIVATE_KEY" == '-----BEGIN '*'PRIVATE KEY-----'* ]] || fail 'the secret RELEASE_APP_PRIVATE_KEY is not a private key. It has to be the whole content of the .pem file'
