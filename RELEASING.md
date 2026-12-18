# Releasing

A release has two parts, in two repositories:

1. The workflow `release` in this repository builds, signs and attests the plugins and attaches them as `maven-repository.zip` to a GitHub release. Its last job opens a pull request in [framefork/maven.framefork.org](https://github.com/framefork/maven.framefork.org).
2. You merge that pull request. This publishes the version on `https://maven.framefork.org`.

**Each part is final.** The GitHub release is immutable: its file and its tag cannot change, only its title and its text. A published version cannot be replaced either. A mistake always needs a new version.

The examples below release version `0.8.0` and continue with `0.9.0`.

## Before releasing

The commit to release is the head of `main`. The workflow refuses a commit without a green `Run Checks via Gradle` run for its push, so check that first:

```bash
# the commit that will be released
git ls-remote https://github.com/framefork/framefork-gradle-plugins.git refs/heads/main

# the latest CI run on main: headSha must equal the commit above, and conclusion must be "success"
gh run list --repo framefork/framefork-gradle-plugins --workflow gradle-build.yml \
  --branch main --event push --limit 1 --json headSha,status,conclusion
```

**The version bump of the last release cannot be released.** It has no build, because GitHub starts none for a push of the workflow's own token. The next release needs a commit after it, such as a merged pull request.

Do not merge a change of a file in `.github/workflows/` while a release runs. GitHub then refuses to create the release, because the workflow files of the released commit differ from those on `main`, and the workflow's token may not change workflow files. Other merges do no harm: the tag goes on the commit that was built.

## 1. Run the release workflow

```bash
gh workflow run release.yml --repo framefork/framefork-gradle-plugins -f version=0.8.0 -f nextVersion=0.9.0
```

- `version`: the version to release, exactly three numbers. Release candidates such as `1.0.0-rc-1` are not possible.
- `nextVersion`: the next development version, also three numbers, without `-SNAPSHOT`. The workflow writes it to `gradle.properties` after the release, also if it is lower than the version there. For a patch release of an older version, pass the version that the file has already.

**The version has to follow one that is released already,** which means that it has a tag `vX.Y.Z`: one of the three numbers is one higher, and the numbers after it are 0. After `0.7.3` that is `0.7.4`, `0.8.0` or `1.0.0`. Every released version counts, not only the newest, so a library on Maven Central can still release from a branch for an older line. The first version of a new library has to start with 0, for example `0.1.0`. If the version does not fit, the job Build stops before it builds, and says which versions are possible.

It does not matter which version `gradle.properties` has. For example, to release the patch `0.7.4` while `main` has `version=0.8.0-SNAPSHOT`, use `-f version=0.7.4 -f nextVersion=0.8.0`; the file then stays as it is. The patch contains everything that is on `main`.

Find the run and wait for it:

```bash
gh run list --repo framefork/framefork-gradle-plugins --workflow release.yml --limit 1
gh run watch <run-id> --repo framefork/framefork-gradle-plugins --exit-status
```

The workflow has six jobs:

| Job | What it does | What it may do |
| --- | --- | --- |
| Build | Runs `./gradlew publish` and checks the result against the rules of Maven Central | Read the repository. It runs the project's code, so it gets no secret |
| Check the access to the Maven repository | Makes the token that the last job needs, and throws it away. So a missing value stops the release before anything is public | Use the key of the GitHub App |
| Sign | Signs every file with the framefork key | Use the signing key |
| Attest and release | Packs the zip, attests it and every file in it, tags the commit and creates the GitHub release | Write to the repository and attest |
| Bump to the next snapshot version | Pushes `version=<nextVersion>-SNAPSHOT` to `main`, unless `main` has it already | Write to the repository |
| Open the pull request in the Maven repository | Checks the release again, and opens the draft pull request with its record | Push branches and open pull requests in `framefork/maven.framefork.org`, as the GitHub App |

### If a job fails

Read the error first. As long as there is no GitHub release for the version, nothing is public.

| What failed | What to do |
| --- | --- |
| Build | Fix the cause, push the fix, and start a new run with the same version |
| Check the access to the Maven repository | Fix the secret or the variable that the message names, and choose "Re-run failed jobs" |
| Sign | Fix the cause, for example the secret, and choose "Re-run failed jobs" |
| Attest and release, because the tag or the release exists with other contents | Release a new version. The run changed nothing |
| Attest and release, for any other reason | Choose "Re-run failed jobs". It uses the same signatures, so the zip stays the same. If the release exists already, the job skips what is done |
| Bump | The release is out and good. Choose "Re-run failed jobs". If a rule of the repository refuses the push, change `version` in `gradle.properties` by hand |
| Open the pull request | The release is out and good. Read the message, and choose "Re-run failed jobs". If that does not help, open the pull request yourself, as the [README there](https://github.com/framefork/maven.framefork.org#publish-a-version) describes |
| Any job, because someone canceled the run | Choose "Re-run failed jobs". If the job "Attest and release" was canceled, look for a draft release of this version on the [releases page](https://github.com/framefork/framefork-gradle-plugins/releases) and delete it |

**Use "Re-run failed jobs", not "Re-run all jobs" and not a new run, once the job Sign has passed.** Signing again gives other signatures and so another zip. If the release exists by then, "Re-run all jobs" fails in the job "Attest and release" and says "Release a new version", and a new run fails at the start because the version is released already. Ignore both if the existing release comes from your first run: the release is good. Do the version bump by hand, and open the pull request yourself.

If the job cannot create the release although everything before it worked, create it by hand within 30 days, with the zip that the run has kept. Your `gh` login needs the scope `workflow` if workflow files on `main` have changed since:

```bash
gh run download <run-id> --repo framefork/framefork-gradle-plugins --name maven-repository
sha=$(gh run view <run-id> --repo framefork/framefork-gradle-plugins --json headSha --jq .headSha)
gh release create v0.8.0 maven-repository.zip --repo framefork/framefork-gradle-plugins --target "$sha" --title v0.8.0 --generate-notes
```

Then set the next version in `gradle.properties` by hand, and open the pull request yourself. This works only if the step "Attest the zip and every file in it" was successful. Without the attestation, the Maven repository refuses the release.

GitHub keeps the files of a run for 30 days, the signed ones included, and every GitHub user can download them. So a version that you give up after the job Sign is not secret.

### The version bump

The action [`bump-snapshot-version`](.github/actions/bump-snapshot-version/action.yml) pushes the next version to `main`. If someone pushed to `main` at the same time, it starts over from the new `main`, up to 5 times.

- If `main` already has the next version, it does nothing.
- If `main` has another version than the released commit, it fails without a change. Someone changed the version during the release, and you decide what it should be.

### Secrets

The workflow uses three secrets and one variable of the framefork organization:

- `JRELEASER_GPG_SECRET_KEY` and `JRELEASER_GPG_PASSPHRASE` in the job Sign. The names come from the libraries that release with JReleaser and use the same secrets.
- `RELEASE_APP_PRIVATE_KEY` and the variable `RELEASE_APP_CLIENT_ID`, for the GitHub App `release-maven-framefork-org`. It is installed only on `framefork/maven.framefork.org`, and cannot merge there. If its key leaks, make a new one and store it; no release is affected.

Everything else uses the token that GitHub makes for each job. No job with code of the project gets a secret.

The caller [`release.yml`](.github/workflows/release.yml) names the fingerprint of the key, and the job Sign stops if the secret is another key.

## 2. Check the GitHub release

```bash
gh release view v0.8.0 --repo framefork/framefork-gradle-plugins --json isImmutable,targetCommitish,assets --jq '{isImmutable, targetCommitish, assets: [.assets[].name]}'

gh release download v0.8.0 --repo framefork/framefork-gradle-plugins --pattern maven-repository.zip
gh attestation verify maven-repository.zip --repo framefork/framefork-gradle-plugins \
  --signer-workflow framefork/framefork-gradle-plugins/.github/workflows/shared-maven-repository-release.yml
```

`isImmutable` has to be `true`, and `maven-repository.zip` has to be the only asset.

## 3. Publish it

The last job of the workflow has opened a draft pull request in [framefork/maven.framefork.org](https://github.com/framefork/maven.framefork.org/pulls). The summary of the run has the link. Its "Files changed" has to show exactly one new file, the record of this version. Mark the pull request as ready and merge it. **This publishes the version for good.**

Then check that the plugin is there:

```bash
curl -fsS -o /dev/null -w '%{http_code}\n' \
  https://maven.framefork.org/org/framefork/build/org.framefork.build.gradle.plugin/0.8.0/org.framefork.build.gradle.plugin-0.8.0.pom
```

## 4. Write the changelog

GitHub fills the text of the release with a list of pull requests. Replace it with notes for the people who use the plugins. This is possible at any time, also on an immutable release. If the workflow files on `main` have changed since the release, your `gh` login needs the scope `workflow` (`gh auth refresh -s workflow`), otherwise GitHub answers 404:

```bash
gh release edit v0.8.0 --repo framefork/framefork-gradle-plugins --notes-file RELEASE_NOTES.md
```

Good notes describe **what changed for a consumer**: new or changed `framefork { }` knobs, new conventions or behavior, and everything that needs an action on an upgrade. See the [notes of `v0.1.0`](https://github.com/framefork/framefork-gradle-plugins/releases/tag/v0.1.0) for an example.

## Releasing the other framefork repositories

This repository holds two reusable release workflows. Their headers list what a repository needs.

- [`shared-jreleaser-release.yml`](.github/workflows/shared-jreleaser-release.yml) publishes to Maven Central with JReleaser. The framefork libraries use it.
- [`shared-maven-repository-release.yml`](.github/workflows/shared-maven-repository-release.yml) makes a GitHub release for `maven.framefork.org`. This repository uses it.

A library calls the first one from its own `.github/workflows/jreleaser-release.yml`, pinned to a release tag of this repository:

```yaml
name: Release using JReleaser

on:
  workflow_dispatch:
    inputs:
      version:
        description: 'Release version'
        required: true
      nextVersion:
        description: 'Next version after release (-SNAPSHOT will be added automatically)'
        required: true

permissions:
  actions: read
  contents: write

jobs:
  release:
    uses: framefork/framefork-gradle-plugins/.github/workflows/shared-jreleaser-release.yml@<tag>
    with:
      version: ${{ inputs.version }}
      next-version: ${{ inputs.nextVersion }}
    secrets: inherit
```

The [rules for the two versions](#1-run-the-release-workflow) are the same in both workflows, and so is the rule that the version bump cannot be released.

**When you raise `<tag>` from v0.7.3 or older,** change this in the library:

- Grant `contents: write` in place of `contents: read`. Otherwise GitHub does not start the workflow at all.
- The secret `JRELEASER_GITHUB_TOKEN` is not used any more.
- Look at the rules of the branch that you release from. The version bump is pushed with the token of the job, which cannot be exempt from branch protection. If a rule refuses it, the release is still complete, and you set the version by hand.
- In a private repository, set `release.github.milestone.close: false` in `jreleaser.yml`. JReleaser otherwise looks for milestones after the release, and the token of the job may not read them there.

**A branch for an older line needs the same files in `.github/workflows/` as the default branch.** GitHub refuses a release of a commit that adds or changes one. The workflow checks that before it publishes anything. Copy changes of these files to the older branch too.

### If a release to Maven Central fails

If only the job "Bump to the next snapshot version" failed, the release is complete: choose "Re-run failed jobs", or set the version by hand.

Everything else is one job, so "Re-run failed jobs" starts it from the beginning. JReleaser first uploads everything to Maven Central and waits for the result. Then it makes the tag and the GitHub release. **A tag alone does not prove that the version is on Central:** JReleaser also goes on if Central fails at the very end, or takes longer than JReleaser waits. So look at the [deployments on Central](https://central.sonatype.com/publishing/deployments) and at the tags first:

| How far it got | What to do |
| --- | --- |
| Nothing is on Central, and there is no tag | Choose "Re-run failed jobs", or fix the cause and start a new run with the same version |
| A deployment is still in progress on Central | Wait until it is published or has failed, and then continue with the row that fits. If it stays at `VALIDATED`, nothing will finish it: drop it there, and continue with the first row |
| The version is on Central, but has no tag | Create the tag and the GitHub release by hand on the released commit, as shown below. Then choose "Re-run failed jobs", which now only bumps the version. Without the tag, a repeated run fails, because JReleaser refuses a version that Central has |
| The tag exists, but the deployment on Central has failed | Release a new version. This one cannot be released again, because a repeated run only bumps the version and a new run refuses it |
| The tag exists, and the version is on Central | Check that the GitHub release exists and has its text, and add by hand what is missing. Then choose "Re-run failed jobs". It only bumps the version: it uploads nothing and does not touch the GitHub release |
| The tag points to another commit than the run | Somebody pushed to the branch at the last moment, or made the tag. A repeated run is refused. Compare the commits, then set the next version in `gradle.properties` by hand |

```bash
sha=$(gh run view <run-id> --repo framefork/<library> --json headSha --jq .headSha)
gh release create v<version> --repo framefork/<library> --target "$sha" --title v<version> --generate-notes
```

### Release to maven.framefork.org

The library needs an entry in `libraries.toml` of [framefork/maven.framefork.org](https://github.com/framefork/maven.framefork.org#add-a-library-or-an-artifact) first. Without it, the GitHub release is made, and only the last job fails. Add the entry then, and choose "Re-run failed jobs".

**The repository needs immutable releases switched on before its first release.** Switch them on in the settings of the repository, under Releases, or with `gh api -X PUT repos/framefork/<library>/immutable-releases`. Without the setting, GitHub makes a release whose zip and tag can still be replaced. The [check of the release](#2-check-the-github-release) then fails, because `isImmutable` is `false`, and the Status workflow of the Maven repository turns red for it. With the setting on, the rules from [the start of this file](#releasing) apply:

- A file that a release misses cannot be added later. Release a new version.
- A deleted release uses up its version number for good. GitHub never accepts its tag again.
- Switching the setting on does not lock the releases that exist already. GitHub locks an old release as soon as someone edits it, for example its text.

Do not switch the setting on for a library that releases to Maven Central. Its `jreleaser.yml` has `overwrite: true`, so JReleaser deletes an existing GitHub release of the version and makes it again. With an immutable release, the delete uses up the version number, and the new release fails.

Copy [`release.yml`](.github/workflows/release.yml) and replace `./` at the start of `uses:` with `framefork/framefork-gradle-plugins/`, and add `@v<version>` at the end, a version tag of this repository. **Do not use a commit hash or a branch there:** the Maven repository refuses such a release, so the job Build stops before it builds. Set `java-version` to the JDK of your repository, the `jdkVersion` in its `framefork { }` block.

**Releases to `maven.framefork.org` can only come from the default branch of the library.** The Maven repository refuses every other branch, and the job Build therefore stops before it builds. To release from a maintenance branch, the check in [framefork/maven.framefork.org](https://github.com/framefork/maven.framefork.org) has to allow that branch first. Do not create such a release by hand: it could not be published. Releases to Maven Central can come from any branch.

The other `shared-*.yml` workflows hold the build, the dependency submission and the publishing of test results. They work the same way; their inputs are described in the files. A caller has to grant every permission that the jobs of the shared workflow ask for.
