#!/usr/bin/env bash
#
# Tests mode.sh with an imitated gh. Run it from anywhere: .github/actions/choose-release-mode/test.sh

set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
failures=0

commit=1111111111111111111111111111111111111111

# Answers with the content of the file "tag", "annotated" or "release", applies the --jq filter like gh does, and says 404 without that file.
mkdir "${work}/bin"
cat > "${work}/bin/gh" <<'GH'
#!/usr/bin/env bash
[[ "$1 $3" == 'api --jq' ]] || { echo "unexpected call: $*" >&2; exit 2; }
case "$2" in
    repos/framefork/example/git/ref/tags/v1.2.3) file=tag ;;
    repos/framefork/example/git/tags/3333333333333333333333333333333333333333) file=annotated ;;
    repos/framefork/example/releases/tags/v1.2.3) file=release ;;
    *) echo "unexpected path: $2" >&2; exit 2 ;;
esac
[[ ! -e "${FAKE}/error" ]] || { cat "${FAKE}/error" >&2; exit 1; }
[[ -e "${FAKE}/${file}" ]] || { echo '{"message":"Not Found","status":"404"}'; echo 'gh: Not Found (HTTP 404)' >&2; exit 1; }
jq -r "$4" "${FAKE}/${file}"
GH
chmod +x "${work}/bin/gh"

tag() { echo "{\"object\":{\"type\":\"commit\",\"sha\":\"$1\"}}" > "${FAKE}/tag"; }
annotated_tag() {
    tag "$1"
    mv "${FAKE}/tag" "${FAKE}/annotated"
    echo '{"object":{"type":"tag","sha":"3333333333333333333333333333333333333333"}}' > "${FAKE}/tag"
}
release() { # release IMMUTABLE ASSET-NAMES...
    local immutable="$1"
    shift
    jq -n --argjson immutable "$immutable" '{immutable: $immutable, assets: [$ARGS.positional[] | {name: .}]}' --args "$@" > "${FAKE}/release"
}

# expect NAME EXIT-STATUS OUTPUT MESSAGE [DEPLOY-TO]
expect() {
    local status=0
    : > "${FAKE}/output"
    PATH="${work}/bin:${PATH}" GITHUB_REPOSITORY=framefork/example GITHUB_SHA="$commit" GITHUB_OUTPUT="${FAKE}/output" RELEASE_VERSION="${RELEASE_VERSION_OF_CASE-1.2.3}" \
        DEPLOY_TO="${5-maven-central}" GITHUB_REF_TYPE="${REF_TYPE-branch}" GITHUB_REF_NAME="${REF_NAME-main}" bash "${here}/mode.sh" > "${FAKE}/log" 2>&1 || status=$?
    if [[ "$status" == "$2" && "$(< "${FAKE}/output")" == "$3" ]] && grep -qF -- "$4" "${FAKE}/log"; then
        echo "  ok: $1"
    else
        echo "  FAILED: $1: exit ${status}, output '$(< "${FAKE}/output")', log: $(< "${FAKE}/log")"
        failures=$((failures + 1))
    fi
}
start() { export FAKE="${work}/$1"; mkdir "$FAKE"; }

start nothing
expect 'no tag: the run makes the release' 0 'mode=full' 'There is no tag v1.2.3 yet'
expect 'no tag, for maven.framefork.org too' 0 'mode=full' 'There is no tag v1.2.3 yet' maven-framefork-org

start released
tag "$commit"
release true maven-repository.zip
expect 'the release of this commit is complete: the run only deploys it' 0 'mode=deploy-only' 'only deploys its zip to maven-central'
expect 'the same for maven.framefork.org' 0 'mode=deploy-only' 'only deploys its zip to maven-framefork-org' maven-framefork-org

start from-the-tag
tag "$commit"
release true maven-repository.zip
REF_TYPE=tag REF_NAME=v1.2.3 expect 'a run from the tag of the version only deploys' 0 'mode=deploy-only' 'only deploys'
REF_TYPE=tag REF_NAME=v1.2.2 expect 'a run from another tag' 1 '' 'this run is for the tag v1.2.2'
REF_TYPE=other REF_NAME=x expect 'a run from neither a branch nor a tag' 1 '' 'has to run from a branch, or from its tag'

start from-the-tag-mutable
tag "$commit"
release false maven-repository.zip
REF_TYPE=tag REF_NAME=v1.2.3 expect 'a run from the tag of a mutable release' 1 '' 'is not immutable'

start from-a-tag-that-github-does-not-know
REF_TYPE=tag REF_NAME=v1.2.3 expect 'a run from a tag, but GitHub says that it does not exist: never a new release' 1 '' 'GitHub does not know the tag v1.2.3'

start bad-version
for version in 1.2 1.2.3.4 '../1.2.3' $'1.2.3\n::warning::injected'; do
    RELEASE_VERSION_OF_CASE="$version" expect "the version $(printf '%q' "$version")" 1 '' 'is not a version of three numbers'
done

start annotated
annotated_tag "$commit"
release true maven-repository.zip
expect 'an annotated tag on this commit' 0 'mode=deploy-only' 'only deploys'

start other-commit
tag 2222222222222222222222222222222222222222
release true maven-repository.zip
expect 'the tag is on another commit' 1 '' 'v1.2.3 is released already, from 2222222222222222222222222222222222222222, and this run is for 1111111111111111111111111111111111111111'
check_hint() { grep -qF -- 'gh workflow run <workflow> --ref v1.2.3 -f version=1.2.3' "${FAKE}/log" || { echo '  FAILED: no hint how to deploy again'; failures=$((failures + 1)); }; }
check_hint

start annotated-other-commit
annotated_tag 2222222222222222222222222222222222222222
expect 'an annotated tag on another commit' 1 '' 'from 2222222222222222222222222222222222222222'

start tag-only
tag "$commit"
expect 'a tag without a release, or only a draft' 1 '' 'there is no published release for it'

start mutable
tag "$commit"
release false maven-repository.zip
expect 'a mutable release' 1 '' 'is not immutable'

start no-file
tag "$commit"
release true
expect 'a release without a file' 1 '' 'but it has: no file'

start other-file
tag "$commit"
release true other.zip
expect 'a release with another file' 1 '' 'but it has: other.zip'

start more-files
tag "$commit"
release true maven-repository.zip other.zip
expect 'a release with one more file' 1 '' 'but it has: maven-repository.zip, other.zip'

start outage
echo 'gh: Server Error (HTTP 502)' > "${FAKE}/error"
expect 'GitHub gives no answer: that does not mean that there is no tag' 1 '' 'HTTP 502'

start no-permission
echo 'gh: Resource not accessible by integration (HTTP 403)' > "${FAKE}/error"
expect 'the token may not ask' 1 '' 'HTTP 403'

start unknown-target
for target in '' maven_central 'maven-central ' $'maven-central\n::warning::injected'; do
    expect "the deploy target $(printf '%q' "$target")" 1 '' 'has to be maven-central or maven-framefork-org' "$target"
done
if grep -q '^::warning::' "${FAKE}/log"; then echo '  FAILED: a target started a workflow command'; failures=$((failures + 1)); fi

if ((failures > 0)); then
    echo "${failures} check(s) FAILED"
    exit 1
fi
echo 'All checks passed'
