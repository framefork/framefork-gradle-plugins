#!/usr/bin/env bash
#
# Checks that a version follows a released one, by the tags vX.Y.Z on GitHub. All other tags are ignored. Any released version counts, not only the
# newest, so that a branch for an older line can still release:
#   x.y.z needs the tag vx.y.(z-1)      x.y.0 needs any tag vx.(y-1).*      x.0.0 needs any tag v(x-1).*.*
# Without any such tag, the version has to start with 0.
#
# Writes released=true to GITHUB_OUTPUT if this is a repeated run and an earlier attempt of it has made the tag already, otherwise released=false.
#
# Environment: RELEASE_VERSION (three numbers, checked by check-versions.sh), GITHUB_REPOSITORY, GITHUB_SHA, GITHUB_RUN_ATTEMPT, GITHUB_OUTPUT, and a
# token for gh that may read the contents of the repository.

set -euo pipefail
export LC_ALL=C

version="$RELEASE_VERSION"
fail() { echo "::error::$*" >&2; exit 1; }

# From GitHub, because the checkout can be shallow. The hash is the one of the commit, also for an annotated tag.
error="$(mktemp)"
tags="$(gh api --paginate "repos/${GITHUB_REPOSITORY}/tags?per_page=100" --jq '.[] | "\(.name) \(.commit.sha)"' 2> "$error")" ||
    fail "cannot read the tags from GitHub: $(tr '\n' ' ' < "$error")"
rm "$error"
number='(0|[1-9][0-9]{0,8})'
releases="$(sed -nE "s/^v(${number}\.${number}\.${number}) [0-9a-f]+$/\1/p" <<< "$tags" | sort -t. -k1,1n -k2,2n -k3,3n)"
is_released() { grep -qxE "$1" <<< "$releases"; } # is_released REGULAR-EXPRESSION

if [[ -z "$releases" ]]; then
    possible='any version that starts with 0, because there is no release tag yet'
else
    newest="${releases##*$'\n'}"
    IFS=. read -r major minor patch <<< "$newest"
    possible="after the newest version ${newest}: ${major}.${minor}.$((patch + 1)), ${major}.$((minor + 1)).0 or $((major + 1)).0.0"
fi

if is_released "${version//./\\.}"; then
    commit="$(awk -v tag="v${version}" '$1 == tag { print $2 }' <<< "$tags")"
    ((GITHUB_RUN_ATTEMPT > 1)) || fail "v${version} is released already. Possible is ${possible}"
    [[ "$commit" == "$GITHUB_SHA" ]] || fail "the tag v${version} points to ${commit}, not to the commit of this run, ${GITHUB_SHA}. Possible is ${possible}"
    echo 'released=true' >> "$GITHUB_OUTPUT"
    echo "::notice::v${version} was released by an earlier attempt, so it is not published again. Check that its GitHub release is complete"
    exit 0
fi

IFS=. read -r major minor patch <<< "$version"
if [[ -z "$releases" ]]; then
    [[ "$major" == 0 ]]
elif ((patch > 0)); then
    is_released "${major}\.${minor}\.$((patch - 1))"
elif ((minor > 0)); then
    is_released "${major}\.$((minor - 1))\..*"
else
    ((major > 0)) && is_released "$((major - 1))\..*"
fi || fail "${version} does not follow any released version. Possible is ${possible}"

echo 'released=false' >> "$GITHUB_OUTPUT"
echo "v${version} follows a released version, or is the first one"
