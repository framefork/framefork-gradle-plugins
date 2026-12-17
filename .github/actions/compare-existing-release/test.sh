#!/usr/bin/env bash
#
# Tests compare.sh with an imitated gh. Run it from anywhere: .github/actions/compare-existing-release/test.sh

set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
failures=0

commit=1111111111111111111111111111111111111111
echo content > "${work}/maven-repository.zip"
digest="$(sha256sum < "${work}/maven-repository.zip" | cut -d ' ' -f 1)"

# Answers with the content of the file "tag", "annotated" or "release", applies the --jq filter like gh does, and says 404 without that file.
mkdir "${work}/bin"
cat > "${work}/bin/gh" <<'EOF'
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
EOF
chmod +x "${work}/bin/gh"

tag() { echo "{\"object\":{\"type\":\"commit\",\"sha\":\"$1\"}}" > "${FAKE}/tag"; }
annotated_tag() {
    tag "$1"
    mv "${FAKE}/tag" "${FAKE}/annotated"
    echo '{"object":{"type":"tag","sha":"3333333333333333333333333333333333333333"}}' > "${FAKE}/tag"
}
release() { echo "{\"assets\":[$1]}" > "${FAKE}/release"; }
asset() { echo "{\"name\":\"$1\",\"digest\":\"sha256:$2\"}"; }

# expect NAME EXIT-STATUS OUTPUT MESSAGE
expect() {
    local status=0
    : > "${FAKE}/output"
    PATH="${work}/bin:${PATH}" GITHUB_REPOSITORY=framefork/example GITHUB_SHA="$commit" GITHUB_OUTPUT="${FAKE}/output" \
        "${here}/compare.sh" 1.2.3 "${work}/maven-repository.zip" > "${FAKE}/log" 2>&1 || status=$?
    if [[ "$status" == "$2" && "$(< "${FAKE}/output")" == "$3" ]] && grep -qF -- "$4" "${FAKE}/log"; then
        echo "  ok: $1"
    else
        echo "  FAILED: $1: exit ${status}, output '$(< "${FAKE}/output")', log: $(< "${FAKE}/log")"
        failures=$((failures + 1))
    fi
}
start() { export FAKE="${work}/$1"; mkdir "$FAKE"; }

start nothing
expect 'neither tag nor release: the release has to be made' 0 'released=false' 'no release v1.2.3 yet'

start tag-only
tag "$commit"
expect 'the tag is on the released commit, no release: the release has to be made' 0 'released=false' 'no release v1.2.3 yet'

start complete
tag "$commit"
release "$(asset maven-repository.zip "$digest")"
expect 'the release has the same zip: nothing to do' 0 'released=true' 'nothing left to do'

start other-commit
tag 2222222222222222222222222222222222222222
expect 'the tag is on another commit' 1 '' 'points to commit 2222222222222222222222222222222222222222'

start other-commit-same-zip
tag 2222222222222222222222222222222222222222
release "$(asset maven-repository.zip "$digest")"
expect 'the tag is on another commit, although the zip is the same' 1 '' 'not to the released commit'

start annotated
annotated_tag "$commit"
release "$(asset maven-repository.zip "$digest")"
expect 'an annotated tag on the released commit' 0 'released=true' 'nothing left to do'

start annotated-other-commit
annotated_tag 2222222222222222222222222222222222222222
expect 'an annotated tag on another commit: the message names the commit' 1 '' 'points to commit 2222222222222222222222222222222222222222'

start other-zip
tag "$commit"
release "$(asset maven-repository.zip 0000)"
expect 'the release has another zip' 1 '' 'but not with this zip. It has: maven-repository.zip sha256:0000'

start no-file
tag "$commit"
release ''
expect 'the release has no file' 1 '' 'It has: no file'

start more-files
tag "$commit"
release "$(asset maven-repository.zip "$digest"),$(asset other.zip 0000)"
expect 'the release has one more file' 1 '' 'other.zip'

start outage
echo 'gh: Server Error (HTTP 502)' > "${FAKE}/error"
expect 'GitHub gives no answer: that does not mean that there is no release' 1 '' 'HTTP 502'

start no-permission
echo 'gh: Resource not accessible by integration (HTTP 403)' > "${FAKE}/error"
expect 'the token may not ask' 1 '' 'HTTP 403'

if ((failures > 0)); then
    echo "${failures} check(s) FAILED"
    exit 1
fi
echo 'All checks passed'
