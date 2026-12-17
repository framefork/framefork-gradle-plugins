#!/usr/bin/env bash
#
# Checks that gradle-build was green for the commit of this run. Only a build of a push to this branch counts: one of a pull request would let a release run
# from a branch that nobody merged.
#
# Environment: GITHUB_REPOSITORY, GITHUB_SHA, GITHUB_REF_NAME, and a token for gh that may read the Actions and the contents of the repository.

set -euo pipefail

fail() { echo "::error::$*" >&2; exit 1; }

# A version bump is recognized by what it changes: only the line version= in gradle.properties. From GitHub, because the checkout can be shallow.
is_version_bump() {
    [[ "$(gh api "repos/${GITHUB_REPOSITORY}/commits/${GITHUB_SHA}" --jq '
        (.parents | length == 1) and (.files | length == 1) and .files[0].filename == "gradle.properties" and .files[0].status == "modified" and
        ([.files[0].patch | split("\n")[] | select(test("^[-+]")) | test("^[-+]version=")] | length == 2 and all)' 2> /dev/null)" == true ]]
}

run="$(gh api --method GET "repos/${GITHUB_REPOSITORY}/actions/workflows/gradle-build.yml/runs" \
    -f head_sha="$GITHUB_SHA" -f branch="$GITHUB_REF_NAME" -f event=push -f per_page=1 --jq '.workflow_runs[0] // empty')"
if [[ -z "$run" ]]; then
    if is_version_bump; then
        fail "there is nothing new to release: ${GITHUB_SHA} only sets the next version after the last release, and GitHub starts no build for it. Merge a change first"
    fi
    fail "no gradle-build run exists for a push of ${GITHUB_SHA} to ${GITHUB_REF_NAME} — push it and let CI finish first"
fi
status="$(jq -r '.status' <<< "$run")" conclusion="$(jq -r '.conclusion' <<< "$run")"
[[ "$status" == completed && "$conclusion" == success ]] || fail "gradle-build for ${GITHUB_SHA} is status=${status} conclusion=${conclusion} — refusing to release"
echo "gradle-build was green for ${GITHUB_SHA}"
