#!/usr/bin/env bash
#
# Tests check.sh. Run it from anywhere: .github/actions/maven-repository-token/test.sh

set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
failures=0

# expect EXIT-STATUS MESSAGE CLIENT-ID PRIVATE-KEY
expect() {
    local status=0 log
    log="$(CLIENT_ID="$3" PRIVATE_KEY="$4" bash "${here}/check.sh" 2>&1)" || status=$?
    if [[ "$status" == "$1" && "$log" == *"$2"* && "$log" != *hidden* ]]; then
        echo "  ok: exit ${status} ${log}"
    else
        printf '  FAILED: exit %s, log: %q\n' "$status" "$log"
        failures=$((failures + 1))
    fi
}

key=$'-----BEGIN RSA PRIVATE KEY-----\nhidden\n-----END RSA PRIVATE KEY-----'
expect 0 '' client "$key"
expect 0 '' client "${key//RSA /}"
expect 1 'variable RELEASE_APP_CLIENT_ID is empty' '' "$key"
expect 1 'secret RELEASE_APP_PRIVATE_KEY is empty' client ''
expect 1 'is not a private key' client 'hidden'
expect 1 'is not a private key' client $'-----BEGIN CERTIFICATE-----\nhidden'

if ((failures > 0)); then
    echo "${failures} check(s) FAILED"
    exit 1
fi
echo 'All checks passed'
