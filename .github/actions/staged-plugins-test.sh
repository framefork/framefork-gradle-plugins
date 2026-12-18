# shellcheck shell=bash
# Shared by the test.sh of the actions that work on a staged Maven repository; sourced, not run. Every case gets its own copy of what
# `./gradlew publish -Pversion=<version>` has staged, so the tests use real files. The cases of the multi-module fixture use what
# `./gradlew -p .github/actions/test-fixtures/multi-module publish -Pversion=<version>` has staged, the layout of the libraries.

staged="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../build/staging-deploy" && pwd -P)" || { echo "run ./gradlew publish -Pversion=<version> first" >&2; exit 1; }
fixture_staged="$(cd "$(dirname "${BASH_SOURCE[0]}")/test-fixtures/multi-module/build/staging-deploy" && pwd -P)" ||
    { echo "run ./gradlew -p .github/actions/test-fixtures/multi-module publish -Pversion=<version> first" >&2; exit 1; }
main_pom="$(cd "$staged" && find . -name 'framefork-gradle-plugins-*.pom')"
# shellcheck disable=SC2034 # used by the tests that source this file
artifact="${main_pom%.pom}" version="$(basename "$(dirname "$main_pom")")"

work_root="$(mktemp -d)"
trap 'rm -rf "$work_root"' EXIT

failures=0
case_dir=''
status=0

check() {
    local description="$1"
    shift
    if "$@"; then
        echo "  ok: ${description}"
    else
        echo "  FAILED: ${description}"
        failures=$((failures + 1))
    fi
}

setup_case() { # setup_case NAME [STAGED]
    echo "$1"
    case_dir="${work_root}/${1// /-}"
    mkdir -p "$case_dir"
    cp -R "${2-$staged}" "${case_dir}/staged"
}

# The multi-module fixture, staged with the same version as the plugins: two modules of library-published and a Gradle plugin with its marker.
setup_fixture_case() { setup_case "$1" "$fixture_staged"; }

write_checksums() {
    for algorithm in md5 sha1; do "${algorithm}sum" < "$1" | cut -d ' ' -f 1 | tr -d '\n' > "$1.${algorithm}"; done
}

# Prints the output of a case so that it cannot be a workflow command of the job that runs this test.
show_output() { sed 's/##\[/# [/g; s/^/    | /' "${case_dir}/output"; }

# Prints the names of the workflow commands that the runner would execute, as actions/runner does it (ActionCommandManager.cs, ActionCommand.cs):
# a line that starts with ::name, after spaces, or has ##[name] anywhere, unless ::stop-commands:: holds until its token comes.
workflow_commands() {
    tr '\r' '\n' < "${case_dir}/output" | awk '
        { sub(/^[ \t]+/, "") }
        stopped != "" { if ($0 == "::" stopped "::") stopped = ""; next }
        /^::stop-commands::./ { stopped = substr($0, 18); next }
        match($0, /^::[A-Za-z-]+/) { print substr($0, 3, RLENGTH - 2); next }
        match($0, /##\[[A-Za-z-]+/) { print substr($0, RSTART + 3, RLENGTH - 3) }
        END { if (stopped != "") print "still stopped" }'
}

output_contains() { grep -qF -- "$1" "${case_dir}/output"; }
output_lacks() { ! grep -qF -- "$1" "${case_dir}/output"; }
succeeded() { [[ "$status" == 0 ]]; }
failed() { [[ "$status" != 0 ]]; }
equals() { [[ "$1" == "$2" ]]; }

finish() {
    if ((failures > 0)); then
        echo "${failures} check(s) FAILED"
        exit 1
    fi
    echo 'All checks passed'
}
