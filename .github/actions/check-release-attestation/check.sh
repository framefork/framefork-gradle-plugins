#!/usr/bin/env bash
#
# The signer that the deploy to Maven Central accepts for the attestation of a release zip: shared-maven-repository-release.yml of framefork-gradle-plugins,
# called by a release tag v<major>.<minor>.<patch> of that repository. A branch or a commit hash is refused, because what they point to can change.
#
#   check.sh caller WORKFLOW_REF   fails unless job.workflow_ref is such a call. Before the build, so that no release is made that the deploy would refuse.
#   check.sh zip ZIP               verifies the attestation of ZIP with gh, for GITHUB_REPOSITORY and the commit GITHUB_SHA, made on a GitHub-hosted
#                                  runner by that signer. gh reads GH_TOKEN.

set -euo pipefail
export LC_ALL=C

fail() { echo "::error::$*" >&2; exit 1; }
# A value from outside, for the log: ##[ is broken up, so that it cannot be a workflow command; no printed line starts with one of the form ::x::.
safe() { local value="${1//$'\n'/ }"; printf '%s' "${value//##[/# [}"; }

number='(0|[1-9][0-9]*)'
signer="framefork/framefork-gradle-plugins/\.github/workflows/shared-maven-repository-release\.yml@refs/tags/v${number}\.${number}\.${number}"

case "${1-} $#" in
    'caller 2')
        [[ "$2" =~ ^${signer}$ ]] ||
            fail "the shared workflow was called as $(printf '%q' "$2"), and the deploy to Maven Central accepts only a zip that it attested when it was" \
                "called by a release tag. Put a version tag of framefork-gradle-plugins after the @ in 'uses:', for example @v0.10.0, and not a commit hash or a branch"
        echo "The deploy to Maven Central will accept the attestation of this run, made by $2"
        ;;
    'zip 2')
        zip="$2"
        [[ -n "${GITHUB_REPOSITORY-}" && "${GITHUB_SHA-}" =~ ^[0-9a-f]{40}$ ]] || fail "GITHUB_REPOSITORY and GITHUB_SHA have to be set"
        identity="^https://github\.com/${signer}\$"
        echo "Verifying the attestation of $(safe "$zip"): made for ${GITHUB_REPOSITORY} from commit ${GITHUB_SHA}, on a GitHub-hosted runner, by a workflow" \
            "whose identity matches ${identity}"
        signed="$(gh attestation verify "$zip" --repo "$GITHUB_REPOSITORY" --source-digest "$GITHUB_SHA" --deny-self-hosted-runners \
            --cert-identity-regex "$identity" --format json \
            --jq '.[].verificationResult.signature.certificate | [.subjectAlternativeName, .sourceRepositoryRef, .runInvocationURI] | @tsv')" ||
            fail "the attestation of the zip does not verify, see the message of gh above. Nothing was uploaded. Do not deploy this release; find out how the" \
                "zip or the release changed. A release made while the shared workflow was called by a branch or a commit hash never verifies here"
        [[ -n "$signed" ]] || fail "gh verified the attestation, but named no signer. Nothing was uploaded"
        echo 'The attestation verifies. Signed by:'
        while IFS=$'\t' read -r workflow ref run; do
            echo "  $(safe "$workflow"), from $(safe "$ref"), in $(safe "$run")"
        done <<< "$signed"
        ;;
    *)
        fail 'usage: check.sh caller WORKFLOW_REF | check.sh zip ZIP'
        ;;
esac
