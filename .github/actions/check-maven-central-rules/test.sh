#!/usr/bin/env bash
#
# Tests check.sh with the plugins of this repository and with the multi-module fixture:
# ./gradlew publish -Pversion=1.2.3 && ./gradlew -p .github/actions/test-fixtures/multi-module publish -Pversion=1.2.3 && .github/actions/check-maven-central-rules/test.sh

set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source-path=SCRIPTDIR source=../staged-plugins-test.sh
source "${here}/../staged-plugins-test.sh"

# The cases share the downloaded tools.
export RUNNER_TEMP="${work_root}/downloads"
mkdir "$RUNNER_TEMP"

run_check() { # run_check [VERSION]
    status=0
    timeout 60 "${here}/check.sh" "${case_dir}/staged" "${1-$version}" > "${case_dir}/output" 2> "${case_dir}/stderr" || status=$?
    show_output | tail -n 4
}

refuses() { # refuses MESSAGE [VERSION]
    run_check "${@:2}"
    check 'fails' failed
    check "says: $1" output_contains "$1"
    check 'the only workflow command is the error' equals "$(workflow_commands)" error
    check 'everything goes to one stream, so that the order holds' test ! -s "${case_dir}/stderr"
}

# Changes the main POM and its checksums, so that nothing but the change itself can be wrong.
edit_pom() { # edit_pom SED-EXPRESSION
    sed -i "$1" "${case_dir}/staged/${main_pom}"
    write_checksums "${case_dir}/staged/${main_pom}"
}

setup_case 'the plugins as they are'
cp -R "${case_dir}/staged" "${case_dir}/before"
# A java that writes down its environment, to see what JReleaser and the POM checker get.
real_java="${JAVA_HOME:+${JAVA_HOME}/bin/}java"
mkdir -p "${case_dir}/jdk/bin"
printf '#!/bin/bash\nenv >> %q\nexec %q "$@"\n' "${case_dir}/environment" "$(command -v "$real_java")" > "${case_dir}/jdk/bin/java"
chmod +x "${case_dir}/jdk/bin/java"
JAVA_HOME="${case_dir}/jdk" JRELEASER_MAVENCENTRAL_TOKEN=a-secret-of-the-job run_check
check 'succeeds' succeeded
check 'runs no workflow command and leaves none stopped' equals "$(workflow_commands)" ''
check 'JReleaser was started with the recording java' grep -q '^JRELEASER_USER_HOME=' "${case_dir}/environment"
check 'JReleaser gets no variable of the job' equals "$(grep -c a-secret-of-the-job "${case_dir}/environment" || true)" 0
check 'has checked every POM' output_contains "$(find "$staged" -name '*.pom' | wc -l) POMs checked"
check 'was a dry run' output_contains 'dry-run set to true'
check 'leaves the staged files as they were' diff -r "${case_dir}/before" "${case_dir}/staged"

setup_fixture_case 'the multi-module fixture as it is'
run_check
check 'succeeds' succeeded
check 'runs no workflow command and leaves none stopped' equals "$(workflow_commands)" ''
check 'has checked the POMs of the 3 modules and of the marker' output_contains '4 POMs checked'

setup_fixture_case 'the multi-module fixture with a module without sources'
rm "${case_dir}/staged/org/framefork/acorn-gradle-plugin/${version}/acorn-gradle-plugin-${version}.module"*
sed -i '/published-with-gradle-metadata/d' "${case_dir}/staged/org/framefork/acorn-gradle-plugin/${version}/acorn-gradle-plugin-${version}.pom"
write_checksums "${case_dir}/staged/org/framefork/acorn-gradle-plugin/${version}/acorn-gradle-plugin-${version}.pom"
rm "${case_dir}/staged/org/framefork/acorn-gradle-plugin/${version}/acorn-gradle-plugin-${version}-sources.jar"*
refuses 'acorn-gradle-plugin-'"${version}"'-sources.jar is missing'

# The job build runs this check, so such a version is refused before anything is signed.
for other in 1.0.0-RC1 0.8.0.Final; do
    setup_case "version ${other}, which could not be published"
    refuses "the version '${other}' could not be published" "$other"
done

setup_case 'a POM without a license'
edit_pom '/<licenses>/,/<\/licenses>/d'
refuses '<licenses> block is required'

setup_case 'a POM with repositories'
edit_pom 's#</project>#<repositories><repository><id>x</id><url>https://repository.example.com</url></repository></repositories></project>#'
refuses 'has <repositories>'

# Only a warning of the POM checker decides here: the parent is staged too, is correct, and has the description.
setup_case 'a POM that inherits its description'
parent="${case_dir}/staged/org/example/parent/${version}/parent-${version}.pom"
mkdir -p "$(dirname "$parent")"
sed -E '/published-with-gradle-metadata/d; /<dependencies>/,/<\/dependencies>/d; s#^  <groupId>.*#  <groupId>org.example</groupId>#; s#^  <artifactId>.*#  <artifactId>parent</artifactId>#; s#^  <version>.*#&\n  <packaging>pom</packaging>#' \
    "${case_dir}/staged/${main_pom}" > "$parent"
write_checksums "$parent"
edit_pom '/^  <description>/d; s#^  <modelVersion>#  <parent><groupId>org.example</groupId><artifactId>parent</artifactId><version>'"$version"'</version></parent>\n&#'
refuses '<description> is not defined in POM'

# The POM checker prints the description.
echo 'the same, and the description has workflow commands'
sed -i 's|^  <description>.*|  <description>x\n::warning::injected\n##[warning]injected</description>|' "$parent"
write_checksums "$parent"
refuses '<description> is not defined in POM'
check 'the case is real: JReleaser prints the description' grep -q '^::warning::injected' "${case_dir}/output"

setup_case 'a jar without its POM'
rm "${case_dir}/staged/${main_pom}"*
refuses "there is no $(basename "$main_pom") next to it"

setup_case 'a POM with another version than its path'
edit_pom 's#^  <version>.*#  <version>9.9.9</version>#'
refuses 'does not fit the coordinates in the POM'

setup_case 'no POM at all'
find "${case_dir}/staged" -name '*.pom' -delete
refuses 'next to it'

for name in $'x\n::warning::injected.pom' 'y ##[warning]injected.pom'; do
    setup_case "a file name with a workflow command, $(printf '%q' "${name//\//}")"
    cp "${case_dir}/staged/${main_pom}" "${case_dir}/staged/$(dirname "$main_pom")/${name}"
    refuses 'unexpected characters'
done

setup_case 'an unreadable file with a workflow command in its name'
touch "${case_dir}/staged/##[warning]injected"
chmod 000 "${case_dir}/staged/##[warning]injected"
refuses 'unexpected characters'

setup_case 'a named pipe'
mkfifo "${case_dir}/staged/${artifact}-x.pom"
refuses 'neither a regular file nor a directory'

# Without the module file, which names both jars, so that only JReleaser can notice.
remove_module_file() {
    rm "${case_dir}/staged/${artifact}.module"*
    edit_pom '/published-with-gradle-metadata/d'
}

setup_case 'a jar without sources'
remove_module_file
rm "${case_dir}/staged/${artifact}-sources.jar"*
refuses '-sources.jar is missing'

setup_case 'a jar without javadoc'
remove_module_file
rm "${case_dir}/staged/${artifact}-javadoc.jar"*
refuses '-javadoc.jar is missing'

# JReleaser takes it for a build POM and does not check it, but succeeds.
setup_case 'a POM that JReleaser skips'
cp "${case_dir}/staged/${main_pom}" "${case_dir}/staged/${artifact}-build.pom"
write_checksums "${case_dir}/staged/${artifact}-build.pom"
refuses 'JReleaser checked'

setup_case 'a download with other content'
for file in "$RUNNER_TEMP"/pomchecker-*.zip; do echo x >> "$file"; done
mkdir "${case_dir}/bin"
# A curl that always delivers the wrong file.
# shellcheck disable=SC2016
printf '#!/bin/sh\nwhile [ "$1" != -o ]; do shift; done\necho wrong > "$2"\n' > "${case_dir}/bin/curl"
chmod +x "${case_dir}/bin/curl"
PATH="${case_dir}/bin:${PATH}" refuses 'does not have the expected checksum'

finish
