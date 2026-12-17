#!/usr/bin/env bash
#
# Sets version=<NEXT_VERSION>-SNAPSHOT in gradle.properties after a release and pushes the commit to BRANCH.
#
# Every attempt starts over from the current remote branch, so a commit pushed to BRANCH while the release ran does not fail the bump: the push is
# rejected, the script sleeps, fetches the branch again and re-applies the change on top of it.
#
# The script only replaces the version that gradle.properties had in RELEASED_COMMIT. That need not be the released version: 0.7.4 can be released while
# the branch has 0.8.0-SNAPSHOT. If the branch already holds <NEXT_VERSION>-SNAPSHOT (as in that example, or because the job was re-run), it does nothing.
# Any other version means someone changed it by hand during the release, and the script fails instead of overwriting it.
#
# Inputs (environment variables):
#   RELEASED_VERSION  the version that was just released, three numbers
#   NEXT_VERSION      the next development version, three numbers, without -SNAPSHOT
#   RELEASED_COMMIT   the full hash of the commit that was released; it has to be in the clone
#   BRANCH            the branch to push the bump to
#   ATTEMPTS          how many times to try the push, default 5
#   BUMP_SNAPSHOT_RETRY_DELAY_SECONDS  attempt N sleeps N times this before the next attempt, default 5 (the tests set 0)
#
# Run it from the root of a clone whose "origin" remote can be pushed to with the credentials git gets from its config or from its environment.

set -euo pipefail
export LC_ALL=C # in other locales, [0-9] can match more than the ten digits

properties_file='gradle.properties'

fail() {
    echo "::error::$*" >&2
    exit 1
}

require_version() {
    local name="$1" value="$2"
    local number='(0|[1-9][0-9]{0,8})'
    # The same rule as in check-release. %q keeps a rejected value on one line, so it cannot start a workflow command of its own in the log.
    [[ "$value" =~ ^${number}\.${number}\.${number}$ ]] || fail "${name} $(printf '%q' "$value") is not a version of three numbers like 0.8.0"
}

released_version="${RELEASED_VERSION-}"
next_version="${NEXT_VERSION-}"
released_commit="${RELEASED_COMMIT-}"
branch="${BRANCH-}"
attempts="${ATTEMPTS:-5}"
retry_delay="${BUMP_SNAPSHOT_RETRY_DELAY_SECONDS:-5}"

require_version 'released-version' "$released_version"
require_version 'next-version' "$next_version"
[[ "$next_version" != "$released_version" ]] || fail "next-version must differ from released-version '${released_version}'"
[[ "$released_commit" =~ ^[0-9a-f]{40}$ ]] || fail "released-commit $(printf '%q' "$released_commit") is not the full hash of a commit"
git cat-file -e "${released_commit}^{commit}" 2> /dev/null || fail "the released commit ${released_commit} is not in this clone"
[[ -n "$branch" ]] || fail 'branch is empty'
git check-ref-format --branch "$branch" > /dev/null 2>&1 || fail "branch $(printf '%q' "$branch") is not a valid branch name"
[[ "$attempts" =~ ^[1-9][0-9]*$ ]] || fail "attempts $(printf '%q' "$attempts") is not a positive integer"
[[ "$retry_delay" =~ ^[0-9]+$ ]] || fail "BUMP_SNAPSHOT_RETRY_DELAY_SECONDS $(printf '%q' "$retry_delay") is not a non-negative integer"

next_snapshot="${next_version}-SNAPSHOT"
remote_ref="refs/remotes/origin/${branch}"

git config user.name 'Framefork BOT'
git config user.email 'bot@framefork.org'

# Prints the value of the single "version=" line of a commit, or fails when there is none or more than one.
read_version() { # read_version COMMIT NAME-OF-THE-COMMIT
    local lines
    lines="$(git show "$1:${properties_file}" | grep '^version=' || true)"
    [[ -n "$lines" ]] || fail "${properties_file} on $2 has no 'version=' line"
    [[ "$lines" != *$'\n'* ]] || fail "${properties_file} on $2 has more than one 'version=' line"
    printf '%s\n' "${lines#version=}"
}

expected_version="$(read_version "$released_commit" "the released commit")"

for ((attempt = 1; attempt <= attempts; attempt++)); do
    echo "Attempt ${attempt}/${attempts}: bumping ${properties_file} on ${branch} from ${expected_version} to ${next_snapshot} after the release of ${released_version}"

    git fetch --no-tags origin "+refs/heads/${branch}:${remote_ref}"
    git reset --hard "$remote_ref"

    current_version="$(read_version "$remote_ref" "$branch")"
    if [[ "$current_version" == "$next_snapshot" ]]; then
        echo "${branch} already has version=${next_snapshot}, nothing to do"
        exit 0
    fi
    if [[ "$current_version" != "$expected_version" ]]; then
        fail "${properties_file} on ${branch} has version=${current_version}, but the released commit has ${expected_version}. Someone changed it during the release, so it stays as it is; check the branch by hand"
    fi

    # The next version has only digits and dots, none of which is special in a sed replacement.
    sed -i "s/^version=.*\$/version=${next_snapshot}/" "$properties_file"
    git commit --quiet -m "chore: bump version to ${next_snapshot}" -- "$properties_file"
    [[ "$(read_version HEAD 'the new commit')" == "$next_snapshot" ]] || fail "rewriting the version line in ${properties_file} failed"

    if git push origin "HEAD:refs/heads/${branch}"; then
        echo "Pushed version=${next_snapshot} to ${branch}"
        exit 0
    fi

    echo "::warning::Push to ${branch} was rejected on attempt ${attempt}/${attempts}, the branch probably moved during the release"
    if ((attempt < attempts)); then
        sleep "$((attempt * retry_delay))"
    fi
done

fail "could not push version=${next_snapshot} to ${branch} after ${attempts} attempts; bump ${properties_file} by hand"
