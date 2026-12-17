#!/usr/bin/env bash
#
# compare.sh VERSION ZIP: writes released=true to GITHUB_OUTPUT if the GitHub release v<VERSION> exists with exactly this zip, and released=false if
# there is no such release. Everything else is an error. Needs gh with a token, GITHUB_REPOSITORY and GITHUB_SHA.

set -euo pipefail

tag="v$1" zip="$2"
fail() { echo "::error::$*" >&2; exit 1; }
digest="sha256:$(sha256sum < "$zip" | cut -d ' ' -f 1)"

# get PATH FILTER: sets $found. Returns 1 if GitHub says that it does not exist. Any other error ends the script, because it is no answer.
get() {
    local error
    error="$(mktemp)"
    if found="$(gh api "repos/${GITHUB_REPOSITORY}/$1" --jq "$2" 2> "$error")"; then
        rm "$error"
        return 0
    fi
    grep -q 'HTTP 404' "$error" || fail "cannot ask GitHub about ${tag}: $(tr '\n' ' ' < "$error")"
    rm "$error"
    return 1
}

if get "git/ref/tags/${tag}" '"\(.object.type) \(.object.sha)"'; then
    # An annotated tag is an object of its own that points to the commit.
    [[ "$found" != 'tag '* ]] || get "git/tags/${found#tag }" '"\(.object.type) \(.object.sha)"' || fail "the tag ${tag} points to nothing"
    [[ "$found" == "commit ${GITHUB_SHA}" ]] || fail "the tag ${tag} exists and points to ${found}, not to the released commit ${GITHUB_SHA}. Release a new version"
fi
if ! get "releases/tags/${tag}" '[.assets[] | "\(.name) \(.digest)"] | join(", ")'; then
    echo "released=false" >> "$GITHUB_OUTPUT"
    echo "There is no release ${tag} yet"
elif [[ "$found" == "$(basename "$zip") ${digest}" ]]; then
    echo "released=true" >> "$GITHUB_OUTPUT"
    echo "The release ${tag} exists with this zip, so there is nothing left to do"
else
    fail "the release ${tag} exists, but not with this zip. It has: ${found:-no file}. This run has: ${digest}. Nothing was changed. Release a new version"
fi
