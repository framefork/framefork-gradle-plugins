#!/usr/bin/env bash
#
# Tests check-versions.sh, and check-tags.sh and check-build.sh with an imitated gh. Run it from anywhere: .github/actions/check-release/test.sh

set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
failures=0

mkdir "${work}/bin"

start() { # start NAME: a clone whose gradle.properties has a version that has nothing to do with the release
    echo "$1"
    cd "$(mktemp -d -p "$work")"
    printf '# version=1\nversion=3.0.0-SNAPSHOT\nversion.catalog=1\n' > gradle.properties
}

# expect EXIT-STATUS MESSAGE VERSION NEXT-VERSION [REF-TYPE]
expect() {
    local status=0
    RELEASE_VERSION="$3" NEXT_VERSION="$4" GITHUB_REF_TYPE="${5-branch}" bash "${here}/check-versions.sh" > log 2>&1 || status=$?
    if [[ "$status" == "$1" && "$(wc -l < log)" -le 1 ]] && grep -qF -- "$2" log; then
        printf '  ok: %q, then %q\n' "$3" "$4"
    else
        printf '  FAILED: %q, then %q: exit %s, log: %q\n' "$3" "$4" "$status" "$(< log)"
        failures=$((failures + 1))
    fi
}
accepts() { expect 0 "The versions $1 and $2 are valid" "$@"; }

start 'versions of three numbers, whatever gradle.properties has'
for version in 0.8.0 10.20.30 0.0.1 0.999999999.0; do
    accepts "$version" 1.0.0
    accepts 1.0.0 "$version"
    # pack.py and framefork/maven.framefork.org have a wider rule. What starts here must never be refused there, after the release.
    python3 -I - "${here}/../pack-maven-repository/pack.py" "$version" <<'EOF' || { echo "  FAILED: pack.py refuses ${version}"; failures=$((failures + 1)); }
import runpy, sys
sys.exit(not runpy.run_path(sys.argv[1])["VERSION"].fullmatch(sys.argv[2]))
EOF
done

start 'everything else'
for version in 0.8 8 0.8.0.1 1.0.0-RC1 1.0.0-rc-1 0.8.0.Final v0.8.0 0.08.0 00.8.0 0.8.00 0.8.0-SNAPSHOT 0.8.0+x 0,8,0 0.1000000000.0 0.7.18446744073709551617 0.٣.0 0.8.² '' ' 0.8.0' '0.8.0 ' '0.8 .0' $'0.8.0\n' $'0.8.0\n::warning::injected' $'x\n0.8.0'; do
    expect 1 'is not a version of three numbers like 0.8.0' "$version" 1.0.0
    expect 1 'is not a version of three numbers like 0.8.0' 1.0.0 "$version"
done

start 'the same version twice'
expect 1 'the next version has to differ' 0.8.0 0.8.0

start 'a run from a tag'
expect 1 'has to run from a branch' 0.8.0 0.9.0 tag

start 'gradle.properties without a version'
sed -i '/^version=/d' gradle.properties
expect 1 "exactly one line that starts with 'version='" 0.8.0 0.9.0

start 'gradle.properties with two versions'
echo 'version=1' >> gradle.properties
expect 1 "exactly one line that starts with 'version='" 0.8.0 0.9.0

start 'no gradle.properties'
rm gradle.properties
RELEASE_VERSION=0.8.0 NEXT_VERSION=0.9.0 GITHUB_REF_TYPE=branch bash "${here}/check-versions.sh" > log 2>&1 &&
    { echo '  FAILED: accepted'; failures=$((failures + 1)); }
grep -qF "exactly one line that starts with 'version='" log || { echo "  FAILED: $(< log)"; failures=$((failures + 1)); }

# From here on check-tags.sh. The imitated gh answers with the tags in the file "tags", a page of GitHub's answer for each 100 of them, applies the
# --jq filter to each page like gh does, and fails with the content of the file "error", if there is one, after the first page.
cat > "${work}/bin/gh" <<'EOF'
#!/usr/bin/env bash
[[ "$1 $2 $3 $4" == 'api --paginate repos/framefork/example/tags?per_page=100 --jq' ]] || { echo "unexpected call: $*" >&2; exit 2; }
for page in $(seq 0 $(($(wc -l < tags) / 100))); do
    tail -n "+$((page * 100 + 1))" tags | head -n 100 | jq -R 'split(" ") | {name: .[0], commit: {sha: .[1]}}' | jq -s . | jq -r "$5"
    [[ ! -e error ]] || { cat error >&2; exit 1; }
done
EOF
chmod +x "${work}/bin/gh"

commit=1111111111111111111111111111111111111111
other=2222222222222222222222222222222222222222

tags() { # tags NAME TAG...: a repository with these tags
    start "$1"
    : > tags
    for tag in "${@:2}"; do echo "${tag} ${other}" >> tags; done
}

# expect_tags EXIT-STATUS OUTPUT MESSAGE VERSION [ATTEMPT]
expect_tags() {
    local status=0
    : > output
    PATH="${work}/bin:${PATH}" RELEASE_VERSION="$4" GITHUB_REPOSITORY=framefork/example GITHUB_SHA="$commit" GITHUB_RUN_ATTEMPT="${5-1}" GITHUB_OUTPUT=output \
        bash "${here}/check-tags.sh" > log 2>&1 || status=$?
    if [[ "$status" == "$1" && "$(< output)" == "$2" && "$(wc -l < log)" == 1 ]] && grep -qF -- "$3" log; then
        echo "  ok: $4, attempt ${5-1}: $(sed 's/^::[a-z]*:://' log)"
    else
        printf '  FAILED: %s, attempt %s: exit %s, output %q, log: %q\n' "$4" "${5-1}" "$status" "$(< output)" "$(< log)"
        failures=$((failures + 1))
    fi
}
follows() { for value in "$@"; do expect_tags 0 released=false 'follows a released version' "$value"; done; }
refuses() { for value in "${@:2}"; do expect_tags 1 '' "$1" "$value"; done; } # refuses MESSAGE VERSION...

tags 'after 0.7.3' v0.7.3 v0.7.2 v0.7.1 v0.7.0 v0.6.0 v0.1.0
follows 0.7.4 0.8.0 1.0.0 0.6.1 0.1.1 0.2.0
refuses 'does not follow any released version. Possible is after the newest version 0.7.3: 0.7.4, 0.8.0 or 1.0.0' 0.7.5 0.9.0 0.8.1 1.0.1 1.1.0 2.0.0 0.6.2 0.4.0 0.0.1 0.0.0
refuses 'v0.7.3 is released already. Possible is after the newest version 0.7.3: 0.7.4, 0.8.0 or 1.0.0' 0.7.3
refuses 'v0.6.0 is released already' 0.6.0

tags 'an older line' v0.12.1 v1.0.0
follows 0.12.2 0.13.0 1.0.1 1.1.0 2.0.0
refuses 'Possible is after the newest version 1.0.0: 1.0.1, 1.1.0 or 2.0.0' 0.12.3 0.14.0 3.0.0

tags 'the newest is the highest by number' v0.10.0 v0.9.0 v0.2.0
refuses 'after the newest version 0.10.0: 0.10.1, 0.11.0 or 1.0.0' 0.12.0

tags 'numbers are compared as a whole' v0.11.0 v10.1.10
refuses 'does not follow' 0.2.0 1.1.11 0.1.11 2.0.0
follows 0.12.0 10.1.11 10.2.0 11.0.0 1.0.0

tags 'no tags'
follows 0.1.0 0.0.1 0.0.0
refuses 'Possible is any version that starts with 0, because there is no release tag yet' 1.0.0 10.0.0

tags 'only tags that are no releases' backup/v0.9.0 v1.0.0-rc-1 v01.2.3 v1.2 v1.2.3.4 1.2.3 xv1.2.3 v1.2.3x V1.2.3
follows 0.1.0 0.5.0
refuses 'there is no release tag yet' 1.0.0 1.2.4

# shellcheck disable=SC2046
tags 'more than 100 tags' $(seq -f 'backup/%g' 1 250) v0.7.3
follows 0.7.4
refuses 'after the newest version 0.7.3' 0.1.0

for answer in 403 502; do
    tags "GitHub answers ${answer}" v0.7.3
    printf 'gh: some text (HTTP %s)\nx\n' "$answer" > error
    refuses "cannot read the tags from GitHub: gh: some text (HTTP ${answer})" 0.7.4 0.1.0 1.0.0
    : > tags
    refuses 'cannot read the tags from GitHub' 0.1.0
done

tags 'a repeated run whose earlier attempt made the tag' v0.7.3
echo "v0.8.0 ${commit}" >> tags
expect_tags 0 released=true 'v0.8.0 was released by an earlier attempt, so it is not published again' 0.8.0 2
expect_tags 0 released=true 'not published again' 0.8.0 10
expect_tags 1 '' 'v0.8.0 is released already. Possible is after the newest version 0.8.0' 0.8.0 1

tags 'a repeated run whose tag points to another commit' v0.8.0
expect_tags 1 '' "the tag v0.8.0 points to ${other}, not to the commit of this run" 0.8.0 2

tags 'a repeated run without a tag' v0.7.3
expect_tags 0 released=false 'follows' 0.8.0 2
expect_tags 1 '' 'does not follow' 0.9.0 2

# From here on check-build.sh. The imitated gh answers with the files "runs" and "commit", and applies the --jq filter like gh does.
cat > "${work}/bin/gh" <<'EOF'
#!/usr/bin/env bash
case "$*" in
    "api --method GET repos/framefork/example/actions/workflows/gradle-build.yml/runs -f head_sha=1111111111111111111111111111111111111111 -f branch=main -f event=push -f per_page=1 --jq "*) file=runs ;;
    "api repos/framefork/example/commits/1111111111111111111111111111111111111111 --jq "*) file=commit ;;
    *) echo "unexpected call: $*" >&2; exit 2 ;;
esac
[[ -e "$file" ]] || { echo 'gh: Server Error (HTTP 502)' >&2; exit 1; }
jq -r "${@: -1}" "$file"
EOF

# expect_build EXIT-STATUS MESSAGE
expect_build() {
    local status=0
    PATH="${work}/bin:${PATH}" GITHUB_REPOSITORY=framefork/example GITHUB_SHA="$commit" GITHUB_REF_NAME=main bash "${here}/check-build.sh" > log 2>&1 || status=$?
    if [[ "$status" == "$1" ]] && grep -qF -- "$2" log; then
        echo "  ok: $(sed 's/^::[a-z]*:://' log)"
    else
        printf '  FAILED: exit %s, log: %q\n' "$status" "$(< log)"
        failures=$((failures + 1))
    fi
}
runs() { echo "{\"workflow_runs\":[$1]}" > runs; }
# changed PATCH [FILENAME] [STATUS]: a commit with one parent that changes one file
changed() { jq -n --arg patch "$1" --arg name "${2-gradle.properties}" --arg status "${3-modified}" '{parents: [{}], files: [{filename: $name, status: $status, patch: $patch}]}' > commit; }
bump=$'@@ -1,3 +1,3 @@\n group=x\n-version=0.8.0-SNAPSHOT\n+version=0.9.0-SNAPSHOT\n a=1'

start 'a green build'
runs '{"status":"completed","conclusion":"success"}'
expect_build 0 "gradle-build was green for ${commit}"

start 'a build that is not green, also for a version bump'
changed "$bump"
runs '{"status":"completed","conclusion":"failure"}'
expect_build 1 'status=completed conclusion=failure — refusing to release'
runs '{"status":"in_progress","conclusion":null}'
expect_build 1 'status=in_progress conclusion=null — refusing to release'

start 'no build of a version bump'
runs ''
changed "$bump"
expect_build 1 "there is nothing new to release: ${commit} only sets the next version after the last release"

start 'no build of any other commit'
runs ''
other_message="no gradle-build run exists for a push of ${commit} to main"
changed "${bump}"$'\n+b=2'
expect_build 1 "$other_message"
changed $'@@ -1 +1 @@\n-version.catalog=1\n+version.catalog=2'
expect_build 1 "$other_message"
changed $'@@ -0,0 +1 @@\n+version=0.9.0-SNAPSHOT'
expect_build 1 "$other_message"
changed "$bump" other.properties
expect_build 1 "$other_message"
changed "$bump" gradle.properties renamed
expect_build 1 "$other_message"
changed "$bump"
jq '.files += [.files[0] | .filename = "Evil.java"]' commit > two && mv two commit
expect_build 1 "$other_message"
changed "$bump"
jq '.parents += [{}]' commit > merge && mv merge commit
expect_build 1 "$other_message"
jq -n '{parents: [{}], files: [{filename: "gradle.properties", status: "modified"}]}' > commit
expect_build 1 "$other_message"
rm commit
expect_build 1 "$other_message"

start 'GitHub does not answer'
expect_build 1 'HTTP 502'

if ((failures > 0)); then
    echo "${failures} check(s) FAILED"
    exit 1
fi
echo 'All checks passed'
