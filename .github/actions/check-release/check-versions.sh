#!/usr/bin/env bash
#
# Checks the versions that a release was started with, before anything is built. Run it in the root of the clone.
#
# Environment: RELEASE_VERSION, NEXT_VERSION and GITHUB_REF_TYPE

set -euo pipefail
export LC_ALL=C # in other locales, [0-9] can match more than the ten digits

version="${RELEASE_VERSION-}" next_version="${NEXT_VERSION-}"
fail() { echo "::error::$*" >&2; exit 1; }

[[ "${GITHUB_REF_TYPE-}" == branch ]] || fail 'the release has to run from a branch, because the version bump is pushed to it'

number='(0|[1-9][0-9]{0,8})' # at most nine digits, as in check-tags.sh, so that the arithmetic there cannot overflow
for value in "$version" "$next_version"; do
    # %q keeps a refused value on one line, so it cannot start a workflow command of its own in the log.
    [[ "$value" =~ ^${number}\.${number}\.${number}$ ]] || fail "$(printf '%q' "$value") is not a version of three numbers like 0.8.0"
done
[[ "$version" != "$next_version" ]] || fail 'the next version has to differ from the released one'

# The bump changes this line after the release, when it would be too late to notice that it is missing.
[[ "$(grep -c '^version=' gradle.properties)" == 1 ]] || fail "gradle.properties has to have exactly one line that starts with 'version='"

echo "The versions ${version} and ${next_version} are valid"
