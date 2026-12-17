#!/usr/bin/env bash
#
# The same rules for the origin of a release as tools/origin.py in framefork/maven.framefork.org, which checks them in the attestation.
#
# Environment: DEFAULT_BRANCH, WORKFLOW_REF (<owner>/<repository>/<path>@<ref>) and GITHUB_REF. An empty value is refused.

set -euo pipefail
export LC_ALL=C

fail() { echo "::error::$*" >&2; exit 1; }

[[ -n "${DEFAULT_BRANCH-}" && "${GITHUB_REF-}" == "refs/heads/${DEFAULT_BRANCH}" ]] ||
    fail "this run is for $(printf '%q' "${GITHUB_REF-}"), but maven.framefork.org accepts only releases from the default branch, $(printf '%q' "${DEFAULT_BRANCH-}")." \
        "To release from another branch, the check in framefork/maven.framefork.org has to allow that branch first"

number='(0|[1-9][0-9]*)'
workflow='framefork/framefork-gradle-plugins/\.github/workflows/shared-maven-repository-release\.yml'
[[ "${WORKFLOW_REF-}" =~ ^${workflow}@refs/(heads/main|tags/v${number}\.${number}\.${number})$ ]] ||
    fail "the shared workflow was called as $(printf '%q' "${WORKFLOW_REF-}"), and maven.framefork.org would refuse the release." \
        "Put a version tag of framefork-gradle-plugins after the @ in 'uses:', for example @v0.8.0, and not a commit hash or a branch"

echo 'maven.framefork.org accepts releases from this branch and by this workflow'
