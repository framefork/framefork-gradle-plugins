#!/usr/bin/env bash
#
# Checks a staged Maven repository against the rules of Maven Central: check.sh DIRECTORY VERSION
#
# Runs `jreleaser deploy --dry-run` with the jreleaser.yml next to this script on a copy of the directory. Both tools are pinned by checksum, and
# JReleaser starts with an empty environment, so it finds no credentials. Downloads go to RUNNER_TEMP, if set, and are used again from there.

set -euo pipefail
exec 2>&1 # the runner reads the two streams independently, so an error could reach it while the workflow commands are stopped

jreleaser_version=1.27.0
jreleaser_sha256=ed2c86583cca6fdbb9baaeaa2f135a10f7a74092b6200e0d604738b22c6bd52f
# The same version as in jreleaser.yml. JReleaser would download it itself, but without checking it, and if that failed, it would only warn, skip the
# check of the POMs and succeed.
pomchecker_version=1.15.0
pomchecker_sha256=4b19b67ffee054885222cbab74b68736d930f63edb47cddb01a305fed4da3a84

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
directory="$1" version="$2"
fail() { echo "::error::$*" >&2; exit 1; }

[[ -d "$directory" ]] || fail "the directory to check does not exist"
java="${JAVA_HOME:+${JAVA_HOME}/bin/}java"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
downloads="${RUNNER_TEMP:-$work}"

# First, because it also refuses links, special files and unusual names, which nothing below should have to handle. JReleaser does not look at what
# else it refuses: the form of the version, checksums, coordinates, a jar without its POM, no POM at all.
python3 -I "${here}/../pack-maven-repository/pack.py" "$directory" "$version" "${work}/staged.zip" false > /dev/null

download() { # download FILE SHA256 URL
    if ! sha256sum --check --status 2> /dev/null <<< "$2  ${downloads}/$1"; then
        curl -fsSL --retry 3 -o "${downloads}/$1" "$3/$1"
        sha256sum --check --quiet --strict <<< "$2  ${downloads}/$1" || fail "$1 does not have the expected checksum"
    fi
}

download "jreleaser-tool-provider-${jreleaser_version}.jar" "$jreleaser_sha256" "https://github.com/jreleaser/jreleaser/releases/download/v${jreleaser_version}"
download "pomchecker-${pomchecker_version}.zip" "$pomchecker_sha256" "https://github.com/kordamp/pomchecker/releases/download/v${pomchecker_version}"

mkdir -p "${work}/home/caches/pomchecker/${pomchecker_version}" "${work}/tmp" "${work}/check"
unzip -q "${downloads}/pomchecker-${pomchecker_version}.zip" -d "${work}/home/caches/pomchecker/${pomchecker_version}"
cp "${here}/jreleaser.yml" "${work}/check/"
cp -R -- "$directory" "${work}/check/staged"

status=0
# Java does not take user.home from HOME, and the POM checker would read and fill ~/.m2 there. It takes its JVM options from JAVA_OPTS.
(
    cd "${work}/check"
    env -i PATH=/usr/bin:/bin JAVA_HOME="${JAVA_HOME-}" HOME="${work}/home" JRELEASER_USER_HOME="${work}/home" JAVA_OPTS="-Duser.home=${work}/home" \
        "$java" "-Duser.home=${work}/home" "-Djava.io.tmpdir=${work}/tmp" -jar "${downloads}/jreleaser-tool-provider-${jreleaser_version}.jar" deploy --dry-run
) > "${work}/output" 2>&1 || status=$?
# The output has names and contents from the build. The runner must not take any of it for a workflow command, in neither of the two forms ::x:: and
# ##[x], so it is told to ignore commands until a token that nobody could know while the output was written.
# Newer JDKs warn about a library of the POM checker, four lines for every POM. Those are left out.
token="$(< /proc/sys/kernel/random/uuid)"
echo "::stop-commands::${token}"
grep -avE 'WARNING: .*(sun\.misc\.Unsafe|terminally deprecated|reporting this to the maintainers)' "${work}/output" || true
echo "::${token}::"
[[ "$status" == 0 ]] || fail "Maven Central would refuse the staged files, see the log above"

# JReleaser also succeeds when it skipped a POM, so count those that it has really checked.
poms="$(find "$directory" -name '*.pom' | wc -l)"
checked="$(grep -cE '^\[DEBUG\] +\[mavenCentral\] Verifying /.*\.pom$' "${work}/check/out/jreleaser/trace.log" || true)"
[[ "$checked" == "$poms" ]] || fail "JReleaser checked ${checked} of ${poms} POMs"
echo "Maven Central's rules are met, ${checked} POMs checked"
