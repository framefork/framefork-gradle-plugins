#!/usr/bin/env bash
#
# Tests check.sh, with an imitated gh for the attestation. Run it from anywhere: .github/actions/check-release-attestation/test.sh

set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
failures=0
workflow=framefork/framefork-gradle-plugins/.github/workflows/shared-maven-repository-release.yml
commit=1111111111111111111111111111111111111111

# Writes down its arguments, and answers like gh attestation verify with the certificate in the file "certificate": it fails when the subject alternative
# name of the certificate does not match --cert-identity-regex, and applies the --jq filter to the JSON of the verified attestations otherwise.
mkdir "${work}/bin"
cat > "${work}/bin/gh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$@" > "${FAKE}/arguments"
[[ "$1 $2" == 'attestation verify' ]] || { echo "unexpected call: $*" >&2; exit 2; }
regex='' filter=''
arguments=("$@")
for ((i = 0; i < $#; i++)); do
    case "${arguments[i]}" in
        --cert-identity-regex) regex="${arguments[i + 1]}" ;;
        --jq) filter="${arguments[i + 1]}" ;;
    esac
done
[[ -e "${FAKE}/certificate" ]] || { echo 'Error: no attestations found' >&2; exit 1; }
[[ "$(jq -r .subjectAlternativeName "${FAKE}/certificate")" =~ $regex ]] || { echo 'Error: verifying with issuer "sigstore.dev"' >&2; exit 1; }
jq '[{verificationResult: {signature: {certificate: .}}}]' "${FAKE}/certificate" | jq -r "$filter"
EOF
chmod +x "${work}/bin/gh"

certificate() { # certificate SUBJECT-ALTERNATIVE-NAME [SOURCE-REF]
    jq -n --arg san "$1" --arg ref "${2-refs/heads/main}" \
        '{subjectAlternativeName: $san, sourceRepositoryRef: $ref, runInvocationURI: "https://github.com/framefork/example/actions/runs/1/attempts/1"}' \
        > "${FAKE}/certificate"
}

# Prints the names of the workflow commands that the runner would execute, as in staged-plugins-test.sh.
workflow_commands() {
    tr '\r' '\n' < "${FAKE}/log" | awk '
        { sub(/^[ \t]+/, "") }
        match($0, /^::[A-Za-z-]+/) { print substr($0, 3, RLENGTH - 2); next }
        match($0, /##\[[A-Za-z-]+/) { print substr($0, RSTART + 3, RLENGTH - 3) }'
}

# expect NAME EXIT-STATUS MESSAGE ARGUMENTS...
expect() {
    local name="$1" expected="$2" message="$3" status=0
    shift 3
    PATH="${work}/bin:${PATH}" GITHUB_REPOSITORY=framefork/example GITHUB_SHA="${SHA_OF_CASE-$commit}" "${here}/check.sh" "$@" > "${FAKE}/log" 2>&1 || status=$?
    local commands
    commands="$(workflow_commands)"
    if [[ "$status" == "$expected" && "$commands" == "$( ((expected == 0)) || echo error)" ]] && grep -qF -- "$message" "${FAKE}/log"; then
        echo "  ok: ${name}"
    else
        echo "  FAILED: ${name}: exit ${status}, workflow commands '${commands}', log: $(< "${FAKE}/log")"
        failures=$((failures + 1))
    fi
}
start() { export FAKE="${work}/${1// /-}"; mkdir "$FAKE"; }
equals() { [[ "$1" == "$2" ]]; }
log_contains() { grep -qF -- "$1" "${FAKE}/log"; }
check() { # check NAME COMMAND...
    if "${@:2}"; then echo "  ok: $1"; else echo "  FAILED: $1: log: $(< "${FAKE}/log")"; failures=$((failures + 1)); fi
}

echo 'the caller'
start caller
for ref in refs/tags/v0.10.0 refs/tags/v0.0.0 refs/tags/v10.20.30; do
    expect "accepts ${ref}" 0 "will accept the attestation of this run, made by ${workflow}@${ref}" caller "${workflow}@${ref}"
done
for ref in refs/heads/main refs/heads/v0.10.0 refs/tags/main refs/tags/0.10.0 refs/tags/v0.10 refs/tags/v0.10.0-rc-1 refs/tags/v00.10.0 refs/tags/v0.10.0.1 \
    refs/pull/15/merge 1111111111111111111111111111111111111111 v0.10.0 '' $'refs/tags/v0.10.0\n::warning::x'; do
    expect "refuses $(printf '%q' "$ref")" 1 "Put a version tag of framefork-gradle-plugins after the @ in 'uses:'" caller "${workflow}@${ref}"
done
for other in '' "somebody/${workflow#*/}@refs/tags/v0.10.0" "x${workflow}@refs/tags/v0.10.0" "${workflow/release.yml/releaseXyml}@refs/tags/v0.10.0" \
    "${workflow/shared-maven/other}@refs/tags/v0.10.0" "${workflow}@refs/tags/v0.10.0@refs/heads/main"; do
    expect "refuses the call $(printf '%q' "$other")" 1 'the shared workflow was called as' caller "$other"
done

echo 'the attestation of a zip'
start signed-by-a-tag
certificate "https://github.com/${workflow}@refs/tags/v0.10.0"
expect 'accepts the workflow called by a release tag' 0 'The attestation verifies. Signed by:' zip release/maven-repository.zip
check 'says what it verifies' log_contains "Verifying the attestation of release/maven-repository.zip: made for framefork/example from commit ${commit}, on a GitHub-hosted runner"
check 'names the signer, the ref and the run' log_contains \
    "  https://github.com/${workflow}@refs/tags/v0.10.0, from refs/heads/main, in https://github.com/framefork/example/actions/runs/1/attempts/1"
identity='^https://github\.com/framefork/framefork-gradle-plugins/\.github/workflows/shared-maven-repository-release\.yml@refs/tags/v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$'
check 'asks gh for this repository, this commit, a GitHub-hosted runner and the signer at a release tag' equals \
    "$(head -n 12 "${FAKE}/arguments")" \
    "$(printf '%s\n' attestation verify release/maven-repository.zip --repo framefork/example --source-digest "$commit" --deny-self-hosted-runners \
        --cert-identity-regex "$identity" --format json)"

for san in "https://github.com/${workflow}@refs/heads/main" "https://github.com/${workflow}@refs/tags/v0.10.0-rc-1" \
    "https://github.com/${workflow}@1111111111111111111111111111111111111111" "https://github.com/${workflow}@refs/tags/v0.10.0x" \
    "https://github.com/somebody/${workflow#*/}@refs/tags/v0.10.0" "https://github.com/${workflow/shared-maven/other}@refs/tags/v0.10.0" \
    "https://example.com/${workflow}@refs/tags/v0.10.0" "https://github.com/${workflow}@refs/tags/v0.10.0"$'\nx'; do
    start "signed by $(printf '%q' "$san" | tr -c 'A-Za-z0-9.-' '-')"
    certificate "$san"
    expect "refuses an attestation signed by $(printf '%q' "$san")" 1 'the attestation of the zip does not verify' zip release/maven-repository.zip
done

start no-attestation
expect 'refuses a zip without an attestation' 1 'Nothing was uploaded' zip release/maven-repository.zip
check 'shows the message of gh' log_contains 'Error: no attestations found'

start injected-ref
certificate "https://github.com/${workflow}@refs/tags/v0.10.0" 'refs/heads/x##[warning]injected'
expect 'prints a source ref with a workflow command as none' 0 'from refs/heads/x# [warning]injected' zip release/maven-repository.zip

start no-commit
certificate "https://github.com/${workflow}@refs/tags/v0.10.0"
SHA_OF_CASE='' expect 'refuses to verify without the commit' 1 'GITHUB_REPOSITORY and GITHUB_SHA have to be set' zip release/maven-repository.zip

start usage
expect 'refuses an unknown use' 1 'usage: check.sh' verify release/maven-repository.zip
expect 'refuses a missing argument' 1 'usage: check.sh' zip

if ((failures > 0)); then
    echo "${failures} check(s) FAILED"
    exit 1
fi
echo 'All checks passed'
