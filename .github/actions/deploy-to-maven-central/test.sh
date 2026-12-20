#!/usr/bin/env bash
#
# Tests deploy.py against fake-portal.py, an imitation of the Central Portal. Run it from anywhere: .github/actions/deploy-to-maven-central/test.sh

set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
work_root="$(mktemp -d)"
portal_pid=''
trap '[[ -z "$portal_pid" ]] || kill "$portal_pid" 2> /dev/null; rm -rf "$work_root"' EXIT

failures=0
case_dir=''
status=0

# The $(...) is meant literally, it must not run.
# shellcheck disable=SC2016
username='a-user-of-the-portal' token='a-token-$(touch pwned)-of-the-portal'
authorization="Bearer $(printf '%s:%s' "$username" "$token" | base64 -w 0)"

# A zip in the layout that pack-maven-repository writes: two POMs, a jar with bytes that look like a multipart boundary, and the files around them.
zip="${work_root}/maven-repository.zip"
python3 -I - "$zip" <<'EOF'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w") as archive:
    for name in ["org/framefork/acorn-core/1.2.3/acorn-core-1.2.3.pom", "org/framefork/acorn/org.framefork.acorn.gradle.plugin/1.2.3/org.framefork.acorn.gradle.plugin-1.2.3.pom"]:
        for suffix in ["", ".asc", ".md5", ".sha1"]:
            archive.writestr(name + suffix, "<project/>")
    archive.writestr("org/framefork/acorn-core/1.2.3/acorn-core-1.2.3.jar", bytes(range(256)) * 64 + b"\r\n--boundary\r\n")
EOF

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

setup_case() {
    echo "$1"
    case_dir="${work_root}/${1// /-}"
    mkdir -p "${case_dir}/portal"
    : > "${case_dir}/portal/requests"
}

# Prints the names of the workflow commands that the runner would execute, as in staged-plugins-test.sh.
workflow_commands() {
    tr '\r' '\n' < "${case_dir}/output" | awk '
        { sub(/^[ \t]+/, "") }
        match($0, /^::[A-Za-z-]+/) { print substr($0, 3, RLENGTH - 2); next }
        match($0, /##\[[A-Za-z-]+/) { print substr($0, RSTART + 3, RLENGTH - 3) }'
}

run_deploy() { # run_deploy [ZIP] [VERSION]: with the files that the case has written into ${case_dir}/portal
    status=0
    python3 -I -B "${here}/fake-portal.py" "${case_dir}/portal" &
    portal_pid=$!
    for _ in {1..100}; do [[ -e "${case_dir}/portal/port" ]] && break; python3 -c 'import time; time.sleep(0.05)'; done
    (
        cd "$case_dir"
        env MAVEN_CENTRAL_USERNAME="${USERNAME_OF_CASE-$username}" MAVEN_CENTRAL_TOKEN="${TOKEN_OF_CASE-$token}" \
            MAVEN_CENTRAL_PORTAL="http://127.0.0.1:$(< "${case_dir}/portal/port")" POLL_SECONDS=0.05 POLL_TIMEOUT_SECONDS="${TIMEOUT_OF_CASE-5}" \
            GITHUB_STEP_SUMMARY="${case_dir}/summary" timeout 30 python3 -I -B "${here}/deploy.py" "${1-$zip}" "${2-1.2.3}" acorn-1.2.3
    ) > "${case_dir}/output" 2>&1 || status=$?
    kill "$portal_pid"
    wait "$portal_pid" 2> /dev/null || true
    portal_pid=''
    sed 's/##\[/# [/g; s/^/    | /' "${case_dir}/output"
    touch "${case_dir}/summary"
    check 'the token is not in the log' output_lacks "$token"
    check 'the user is not in the log' output_lacks "$username"
    check 'the authorization header is not in the log' output_lacks "${authorization#Bearer }"
    check 'the token was not executed' test ! -e "${case_dir}/pwned"
    check 'every request had the authorization of the token' equals "$(jq -r '.authorization' "${case_dir}/portal/requests" | sort -u)" \
        "$([[ -s "${case_dir}/portal/requests" ]] && echo "$authorization")"
}

output_contains() { grep -qF -- "$1" "${case_dir}/output"; }
output_lacks() { ! grep -qF -- "$1" "${case_dir}/output"; }
summary_contains() { grep -qF -- "$1" "${case_dir}/summary"; }
succeeded() { [[ "$status" == 0 ]]; }
failed() { [[ "$status" != 0 ]]; }
equals() { [[ "$1" == "$2" ]]; }
requests() { jq -r '"\(.method) \(.path)"' "${case_dir}/portal/requests"; }
count_requests() { requests | grep -cxF -- "$1" || true; }
uploaded_nothing() { equals "$(count_requests 'POST /api/v1/publisher/upload')" 0; }
only_error() { equals "$(workflow_commands)" error; }

setup_case 'a deployment that Maven Central publishes'
echo '["PENDING", "VALIDATING", "VALIDATED", "PUBLISHING", "PUBLISHED"]' > "${case_dir}/portal/states"
run_deploy
check 'succeeds' succeeded
check 'asks for both POMs whether they are published' equals "$(jq -r 'select(.path | endswith("/published")) | .query | "\(.namespace):\(.name):\(.version)"' "${case_dir}/portal/requests")" \
    $'org.framefork:acorn-core:1.2.3\norg.framefork.acorn:org.framefork.acorn.gradle.plugin:1.2.3'
check 'says what it asks the Portal for each POM and what came back' equals "$(grep -F '  GET ' "${case_dir}/output")" \
    $'  GET /api/v1/publisher/published?namespace=org.framefork&name=acorn-core&version=1.2.3: HTTP 200, published false\n  GET /api/v1/publisher/published?namespace=org.framefork.acorn&name=org.framefork.acorn.gradle.plugin&version=1.2.3: HTTP 200, published false'
check 'uploads once' equals "$(count_requests 'POST /api/v1/publisher/upload')" 1
check 'uploads the zip unchanged' cmp "${case_dir}/portal/bundle" "$zip"
check 'as a deployment that is published automatically, with the name' equals \
    "$(jq -c 'select(.path | endswith("/upload")) | .query' "${case_dir}/portal/requests")" '{"name":"acorn-1.2.3","publishingType":"AUTOMATIC"}'
check 'asks for the status of the deployment it uploaded until it is published' equals \
    "$(jq -r 'select(.path | endswith("/status")) | .query.id' "${case_dir}/portal/requests" | sort | uniq -c | awk '{ print $1, $2 }')" '5 28570f16-da32-4c14-bd2e-c1acc0782365'
check 'says how often it asks' output_contains 'asking the Portal every 0.05 s, for at most 5 s'
check 'says the state and the time on each poll' equals \
    "$(grep -E '^Deployment 28570f16-da32-4c14-bd2e-c1acc0782365: [A-Z]+, [0-9]+ s after the upload$' "${case_dir}/output" | cut -d ' ' -f 3)" \
    $'PENDING,\nVALIDATING,\nVALIDATED,\nPUBLISHING,\nPUBLISHED,'
check 'says that Maven Central has published it' output_contains 'Maven Central has published version 1.2.3'
# The backticks are meant literally, Markdown in the summary.
# shellcheck disable=SC2016
check 'the summary has the deployment' summary_contains '`28570f16-da32-4c14-bd2e-c1acc0782365`'
check 'the summary has the final state' summary_contains 'Final state: PUBLISHED.'
check 'runs no workflow command' equals "$(workflow_commands)" ''

setup_case 'a version that is on Maven Central already'
echo '{"org.framefork:acorn-core": true, "org.framefork.acorn:org.framefork.acorn.gradle.plugin": true}' > "${case_dir}/portal/published"
run_deploy
check 'succeeds' succeeded
check 'says so' output_contains 'All 2 POMs of version 1.2.3 are already on Maven Central, nothing to upload'
check 'says what came back for each POM' equals "$(grep -c ': HTTP 200, published true$' "${case_dir}/output")" 2
check 'uploads nothing' uploaded_nothing
check 'the summary says so' summary_contains 'nothing was uploaded'

setup_case 'a version that is on Maven Central in part'
echo '{"org.framefork:acorn-core": true}' > "${case_dir}/portal/published"
run_deploy
check 'fails' failed
check 'says which POM is published and which is not' output_contains 'only 1 of the 2 POMs of version 1.2.3 are on Maven Central, among them org.framefork:acorn-core:1.2.3, and org.framefork.acorn:org.framefork.acorn.gradle.plugin:1.2.3 is not'
check 'uploads nothing' uploaded_nothing
check 'the only workflow command is the error' only_error

setup_case 'a deployment that the Portal refuses'
echo '[{"deploymentId": "x", "deploymentState": "FAILED", "errors": {"pkg:maven/org.framefork/acorn-core@1.2.3": ["Invalid signature", "::warning::injected", "x ##[warning]injected"]}}]' \
    > "${case_dir}/portal/states"
run_deploy
check 'fails' failed
check 'prints the errors of the Portal' output_contains 'Invalid signature'
check 'says that the Portal refused it' output_contains 'the Portal refused deployment 28570f16-da32-4c14-bd2e-c1acc0782365'
check 'the summary has the final state' summary_contains 'Final state: FAILED'
check 'the only workflow command is the error, the errors of the Portal are none' only_error

setup_case 'a deployment that is not published in time'
echo '["PENDING", "PUBLISHING"]' > "${case_dir}/portal/states"
TIMEOUT_OF_CASE=1 run_deploy
check 'fails' failed
check 'names the deployment and the state' output_contains 'deployment 28570f16-da32-4c14-bd2e-c1acc0782365 was still PUBLISHING after 1 s'
check 'says how to go on' output_contains 'Re-run failed jobs'
check 'the summary has the last state' summary_contains 'Final state: still PUBLISHING after 1 s.'
check 'the only workflow command is the error' only_error

setup_case 'an upload that fails with HTTP 503'
printf '%s\n' '{"status": 503, "body": "::warning::injected\nService Unavailable"}' > "${case_dir}/portal/upload"
run_deploy
check 'fails' failed
check 'says that the upload failed' output_contains 'the upload failed (HTTP 503)'
check 'does not upload again' equals "$(count_requests 'POST /api/v1/publisher/upload')" 1
check 'does not wait for a deployment' equals "$(count_requests 'POST /api/v1/publisher/status')" 0
check 'the only workflow command is the error' only_error

setup_case 'an upload that answers with something else than a deployment id'
echo '{"status": 201, "body": "::warning::injected"}' > "${case_dir}/portal/upload"
run_deploy
check 'fails' failed
check 'says that the upload failed' output_contains 'the upload failed (HTTP 201)'
check 'the only workflow command is the error' only_error

setup_case 'a Portal that does not answer about a deployment for a while'
echo '[{"http": 502}, {"http": 502}, {"http": 502}, "PUBLISHING", {"http": 500}, {"deploymentState": 1}, "PUBLISHED"]' > "${case_dir}/portal/states"
run_deploy
check 'succeeds' succeeded
check 'says on each poll what was wrong' equals "$(grep -oE 'no proper answer from the Portal \(.*\), [0-9]+ s after the upload, [0-9] in a row$' "${case_dir}/output" | sed -E 's/, [0-9]+ s after/, after/')" \
    $'no proper answer from the Portal (HTTP 502), after the upload, 1 in a row\nno proper answer from the Portal (HTTP 502), after the upload, 2 in a row\nno proper answer from the Portal (HTTP 502), after the upload, 3 in a row\nno proper answer from the Portal (HTTP 500), after the upload, 1 in a row\nno proper answer from the Portal (HTTP 200 without a deploymentState), after the upload, 2 in a row'
check 'runs no workflow command' equals "$(workflow_commands)" ''

setup_case 'a Portal that stops answering about a deployment'
echo '["PUBLISHING", {"http": 502}]' > "${case_dir}/portal/states"
run_deploy
check 'fails' failed
check 'says so' output_contains 'the Portal did not answer about deployment 28570f16-da32-4c14-bd2e-c1acc0782365 6 times in a row'
check 'the only workflow command is the error' only_error

setup_case 'a deployment in a state that is not known'
echo '["::warning::injected"]' > "${case_dir}/portal/states"
run_deploy
check 'fails' failed
check 'says so' output_contains 'is in a state that this script does not know'
check 'the only workflow command is the error' only_error

for http in 401 404 500; do
    setup_case "a Portal that answers the question whether a POM is published with HTTP ${http}"
    echo "$http" > "${case_dir}/portal/published-http"
    run_deploy
    check 'fails' failed
    check 'says so' output_contains "the Portal did not say whether org.framefork:acorn-core:1.2.3 is published (HTTP ${http}), so nothing was uploaded"
    check 'uploads nothing' uploaded_nothing
    check 'asks three times only when the Portal had an error' equals "$(count_requests 'GET /api/v1/publisher/published')" "$([[ "$http" == 500 ]] && echo 3 || echo 1)"
    answers="HTTP ${http}, not an answer"
    [[ "$http" != 500 ]] || answers=$'HTTP 500, asking again in 1 s\nHTTP 500, asking again in 2 s\n'"$answers"
    check 'says what came back each time' equals "$(grep -F '  GET /api/v1/publisher/published?namespace=org.framefork&name=acorn-core&' "${case_dir}/output" | sed 's/^.*: //')" "$answers"
done

for answer in '{}' '{"published": "true"}' '[true]'; do
    setup_case "a Portal that answers the question whether a POM is published with ${answer}"
    echo "$answer" > "${case_dir}/portal/published-body"
    run_deploy
    check 'fails' failed
    check 'says so' output_contains 'the Portal did not say whether org.framefork:acorn-core:1.2.3 is published (HTTP 200), so nothing was uploaded'
    check 'says what came back' output_contains '  GET /api/v1/publisher/published?namespace=org.framefork&name=acorn-core&version=1.2.3: HTTP 200, not an answer'
    check 'uploads nothing' uploaded_nothing
done

# Another server, which the Portal redirects to. No request may reach it, so it would answer every one as published, and take every upload.
for path in /api/v1/publisher/published /api/v1/publisher/upload; do
    setup_case "a Portal that redirects ${path} to another address"
    mkdir "${case_dir}/elsewhere"
    : > "${case_dir}/elsewhere/requests"
    echo '{"org.framefork:acorn-core": true, "org.framefork.acorn:org.framefork.acorn.gradle.plugin": true}' > "${case_dir}/elsewhere/published"
    python3 -I -B "${here}/fake-portal.py" "${case_dir}/elsewhere" &
    elsewhere_pid=$!
    for _ in {1..100}; do [[ -e "${case_dir}/elsewhere/port" ]] && break; python3 -c 'import time; time.sleep(0.05)'; done
    jq -n --arg path "$path" --arg location "http://127.0.0.1:$(< "${case_dir}/elsewhere/port")${path}" '{($path): $location}' > "${case_dir}/portal/redirect"
    run_deploy
    kill "$elsewhere_pid"
    wait "$elsewhere_pid" 2> /dev/null || true
    check 'fails' failed
    check 'says that it got the redirect' output_contains '(HTTP 302)'
    check 'no request reaches the other address' equals "$(cat "${case_dir}/elsewhere/requests")" ''
    check 'the only workflow command is the error' only_error
done

for missing in user token; do
    setup_case "no ${missing}"
    if [[ "$missing" == user ]]; then USERNAME_OF_CASE='' run_deploy; else TOKEN_OF_CASE='' run_deploy; fi
    check 'fails' failed
    check 'says so' output_contains 'MAVEN_CENTRAL_USERNAME and MAVEN_CENTRAL_TOKEN have to be set'
    check 'asks the Portal nothing' equals "$(requests)" ''
done

setup_case 'a zip of another version'
run_deploy "$zip" 1.2.4
check 'fails' failed
check 'says so' output_contains "not a POM of version '1.2.4' in the Maven layout"
check 'asks the Portal nothing' equals "$(requests)" ''

setup_case 'a file that is not a zip'
echo 'not a zip' > "${case_dir}/not-a.zip"
run_deploy "${case_dir}/not-a.zip"
check 'fails' failed
check 'says so' output_contains 'is not a readable zip'
check 'asks the Portal nothing' equals "$(requests)" ''

setup_case 'a zip with a POM name that has a workflow command'
cp "$zip" "${case_dir}/injected.zip"
python3 -I -c 'import sys, zipfile; zipfile.ZipFile(sys.argv[1], "a").writestr("x\n::warning::injected.pom", "<project/>")' "${case_dir}/injected.zip"
run_deploy "${case_dir}/injected.zip"
check 'fails' failed
check 'the only workflow command is the error' only_error
check 'asks the Portal nothing' equals "$(requests)" ''

if ((failures > 0)); then
    echo "${failures} check(s) FAILED"
    exit 1
fi
echo 'All checks passed'
