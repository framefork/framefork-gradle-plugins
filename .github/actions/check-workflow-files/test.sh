#!/usr/bin/env bash
#
# Tests check.sh against throwaway git repositories. Run it from anywhere: .github/actions/check-workflow-files/test.sh

set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
failures=0

export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL="${work}/gitconfig"
git config --global user.name 'Test User'
git config --global user.email 'test@example.com'
git config --global init.defaultBranch main
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE

git init --quiet --bare "${work}/origin.git"
git clone --quiet "${work}/origin.git" "${work}/other" 2> /dev/null
cd "${work}/other"

# on BRANCH FILE [TEXT]: commits the file on the branch, or removes it without a text, and pushes
on() {
    git switch --quiet "$1" 2> /dev/null || git switch --quiet --create "$1"
    if (($# > 2)); then mkdir -p "$(dirname "$2")" && echo "$3" > "$2"; else git rm --quiet "$2"; fi
    git add --all
    git commit --quiet -m x
    git push --quiet origin "refs/heads/$1"
}

# expect EXIT-STATUS MESSAGE BRANCH: in a new clone with only the commit of the branch, like actions/checkout makes it
expect() {
    local status=0 clone
    clone="$(mktemp -d -p "$work")"
    git clone --quiet --depth 1 --branch "$3" "file://${work}/origin.git" "$clone"
    (cd "$clone" && GITHUB_SHA="$(git rev-parse HEAD)" GITHUB_REF_NAME="$3" DEFAULT_BRANCH="${default-main}" bash "${here}/check.sh") > "${work}/log" 2>&1 || status=$?
    if [[ "$status" == "$1" ]] && grep -qF -- "$2" "${work}/log"; then
        echo "  ok: $(sed 's/^::[a-z]*:://' "${work}/log")"
    else
        printf '  FAILED: exit %s, log: %q\n' "$status" "$(< "${work}/log")"
        failures=$((failures + 1))
    fi
}
same='The workflow files are the same as on main'

on main .github/workflows/build.yml one
on main .github/actions/x/action.yml one
on main .github/workflows/old.yml one
echo 'the default branch itself'
expect 0 "$same" main
echo 'a branch with other code, and with another action'
on release-0.x src/Main.java two
on release-0.x .github/actions/x/action.yml two
expect 0 "$same" release-0.x
echo 'a branch that lacks a workflow: GitHub minds only additions and changes'
on release-0.x .github/workflows/old.yml
expect 0 "$same" release-0.x
echo 'the default branch went on'
on main .github/workflows/build.yml two
expect 1 'these files of release-0.x differ from the present main: .github/workflows/build.yml .' release-0.x
on release-0.x .github/workflows/build.yml two
expect 0 "$same" release-0.x
echo 'an additional workflow'
on release-0.x .github/workflows/new.yml one
expect 1 'differ from the present main: .github/workflows/new.yml .' release-0.x
echo 'a tag with the name of the default branch'
git push --quiet origin refs/heads/release-0.x:refs/tags/main
expect 1 'differ from the present main: .github/workflows/new.yml .' release-0.x
echo 'a full clone keeps its history'
git clone --quiet "file://${work}/origin.git" "${work}/full"
commits="$(git -C "${work}/full" rev-list --count HEAD)"
(cd "${work}/full" && GITHUB_SHA="$(git rev-parse HEAD)" GITHUB_REF_NAME=main DEFAULT_BRANCH=main bash "${here}/check.sh")
if [[ "$(git -C "${work}/full" rev-list --count HEAD)" != "$commits" ]]; then
    echo '  FAILED: the clone has lost commits'
    failures=$((failures + 1))
fi
echo 'no such branch, or no name'
default=nothing expect 128 "couldn't find remote ref refs/heads/nothing" main
default='' expect 1 'the name of the default branch is empty' main

if ((failures > 0)); then
    echo "${failures} check(s) FAILED"
    exit 1
fi
echo 'All checks passed'
