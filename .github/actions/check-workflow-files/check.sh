#!/usr/bin/env bash
#
# Environment: DEFAULT_BRANCH, GITHUB_SHA, GITHUB_REF_NAME. Run it in a clone that has the commit GITHUB_SHA.

set -euo pipefail

fail() { echo "::error::$*" >&2; exit 1; }

[[ -n "${DEFAULT_BRANCH-}" ]] || fail 'the name of the default branch is empty'
# Without --depth, which would cut the history of a full clone, and JReleaser needs that for the changelog.
git fetch --quiet --no-tags origin "refs/heads/${DEFAULT_BRANCH}"
changed="$(git diff-tree -r --name-only --diff-filter=d --no-renames FETCH_HEAD "$GITHUB_SHA" -- .github/workflows)"
[[ -z "$changed" ]] || fail "GitHub would refuse this release, because these files of ${GITHUB_REF_NAME} differ from the present ${DEFAULT_BRANCH}: $(tr '\n' ' ' <<< "$changed")." \
    "Nothing is published yet. Make them the same on both branches, and start a new release"
echo "The workflow files are the same as on ${DEFAULT_BRANCH}"
