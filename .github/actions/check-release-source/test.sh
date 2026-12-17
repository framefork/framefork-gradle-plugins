#!/usr/bin/env bash
#
# Tests check.sh. Run it from anywhere: .github/actions/check-release-source/test.sh

set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
failures=0
workflow=framefork/framefork-gradle-plugins/.github/workflows/shared-maven-repository-release.yml

# expect EXIT-STATUS MESSAGE GITHUB-REF DEFAULT-BRANCH WORKFLOW-REF
expect() {
    local status=0 log
    log="$(GITHUB_REF="$3" DEFAULT_BRANCH="$4" WORKFLOW_REF="$5" bash "${here}/check.sh" 2>&1)" || status=$?
    if [[ "$status" == "$1" && "$log" == *"$2"* && "$log" != *$'\n'* ]]; then
        printf '  ok: %q, default %q, %q\n' "$3" "$4" "$5"
    else
        printf '  FAILED: %q, default %q, %q: exit %s, log: %q\n' "$3" "$4" "$5" "$status" "$log"
        failures=$((failures + 1))
    fi
}

echo 'accepted'
for ref in refs/heads/main refs/tags/v0.8.0 refs/tags/v10.20.30; do
    expect 0 'accepts' refs/heads/main main "${workflow}@${ref}"
    expect 0 'accepts' refs/heads/master master "${workflow}@${ref}"
done

echo 'another branch than the default one'
for ref in refs/heads/release-0.x refs/heads/main2 refs/heads/x/main refs/tags/main refs/pull/1/merge main '' $'refs/heads/main\n::warning::x'; do
    expect 1 'accepts only releases from the default branch, main.' "$ref" main "${workflow}@refs/tags/v0.8.0"
done
expect 1 'accepts only releases from the default branch' refs/heads/ '' "${workflow}@refs/tags/v0.8.0"

echo 'the shared workflow from somewhere else'
for ref in refs/heads/fp/test refs/heads/main2 refs/heads/v0.8.0 refs/tags/main refs/tags/0.8.0 refs/tags/v0.8 refs/tags/v0.8.0-rc-1 refs/tags/v00.8.0 refs/pull/15/merge \
    1111111111111111111111111111111111111111 main v0.8.0 '' $'refs/heads/main\n::warning::x'; do
    expect 1 "Put a version tag of framefork-gradle-plugins after the @ in 'uses:'" refs/heads/main main "${workflow}@${ref}"
done
for other in '' "somebody/${workflow#*/}@refs/heads/main" "x${workflow}@refs/heads/main" "${workflow/release.yml/releaseXyml}@refs/heads/main" "${workflow/shared-maven/other}@refs/heads/main"; do
    expect 1 'the shared workflow was called as' refs/heads/main main "$other"
done

if ((failures > 0)); then
    echo "${failures} check(s) FAILED"
    exit 1
fi
echo 'All checks passed'
