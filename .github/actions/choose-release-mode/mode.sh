#!/usr/bin/env bash
#
# Writes mode=full or mode=deploy-only to GITHUB_OUTPUT, as action.yml describes, or fails before anything is built. A run from the tag v<version> itself,
# not from a branch, can only deploy: after a release, the version bump has moved the branch, so this is how a new run reaches the released commit.
#
# Environment: RELEASE_VERSION, DEPLOY_TO, GITHUB_REF_TYPE, GITHUB_REF_NAME, GITHUB_REPOSITORY, GITHUB_SHA, GITHUB_OUTPUT, and a token for gh that may read
# the contents of the repository.

set -euo pipefail

fail() { echo "::error::$*" >&2; exit 1; }

case "${DEPLOY_TO-}" in
    maven-central | maven-framefork-org) ;;
    *) fail "deploy-to is $(printf '%q' "${DEPLOY_TO-}"), but has to be maven-central or maven-framefork-org" ;;
esac

# check-versions.sh checks it in a run from a branch, but not in one from a tag. The tag goes into the paths of the API.
number='(0|[1-9][0-9]{0,8})'
[[ "${RELEASE_VERSION-}" =~ ^${number}\.${number}\.${number}$ ]] || fail "$(printf '%q' "${RELEASE_VERSION-}") is not a version of three numbers like 0.8.0"
tag="v${RELEASE_VERSION}"
case "${GITHUB_REF_TYPE-}" in
    branch) ;;
    tag) [[ "${GITHUB_REF_NAME-}" == "$tag" ]] || fail "this run is for the tag $(printf '%q' "${GITHUB_REF_NAME-}"). A run from a tag can only deploy the release of" \
        "that tag again, so start it from ${tag}, or from a branch to make a new release" ;;
    *) fail "the release has to run from a branch, or from its tag to deploy it again" ;;
esac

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

if ! get "git/ref/tags/${tag}" '"\(.object.type) \(.object.sha)"'; then
    [[ "$GITHUB_REF_TYPE" == branch ]] || fail "GitHub does not know the tag ${tag}, although this run is for it"
    echo 'mode=full' >> "$GITHUB_OUTPUT"
    echo "There is no tag ${tag} yet, so this run builds, signs and releases it"
    exit 0
fi

# An annotated tag is an object of its own that points to the commit.
[[ "$found" != 'tag '* ]] || get "git/tags/${found#tag }" '"\(.object.type) \(.object.sha)"' || fail "the tag ${tag} points to nothing"
[[ "$found" == "commit ${GITHUB_SHA}" ]] ||
    fail "${tag} is released already, from ${found#commit }, and this run is for ${GITHUB_SHA}. Release a new version, or, to deploy ${tag} again, start the" \
        "release from the tag: gh workflow run <workflow> --ref ${tag} -f version=${RELEASE_VERSION} -f nextVersion=<any>"
# A draft has no tag yet, so a tag without a release means that someone made it by hand, or deleted the release.
get "releases/tags/${tag}" '"\(.immutable) \([.assets[].name] | join(", "))"' ||
    fail "the tag ${tag} exists, but there is no published release for it. Nothing was changed. Release a new version"
[[ "${found%% *}" == true ]] ||
    fail "the release ${tag} is not immutable, so its zip could still be replaced, and it is not deployed. Switch on immutable releases in the settings of the" \
        "repository, and release a new version"
files="${found#* }"
[[ "$files" == maven-repository.zip ]] || fail "the release ${tag} has to have exactly the file maven-repository.zip, but it has: ${files:-no file}. Release a new version"

echo 'mode=deploy-only' >> "$GITHUB_OUTPUT"
echo "::notice::${tag} is released already, from this commit. This run skips the build, the signing and the release, and only deploys its zip to ${DEPLOY_TO}"
