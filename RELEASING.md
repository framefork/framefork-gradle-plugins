# Releasing

One workflow releases this repository and the framefork libraries: [`shared-maven-repository-release.yml`](.github/workflows/shared-maven-repository-release.yml). It builds, signs and attests one version, and attaches it as `maven-repository.zip` to a GitHub release. Then it deploys that zip, depending on its input `deploy-to`:

- `maven-framefork-org`, used by this repository: its last job opens a pull request in [framefork/maven.framefork.org](https://github.com/framefork/maven.framefork.org). You merge that pull request, and this publishes the version on `https://maven.framefork.org`.
- `maven-central`, used by the libraries: its last job uploads the zip, unchanged, to the Central Portal and waits until Maven Central has published it.

**Each part is final.** The GitHub release is immutable: its file and its tag cannot change, only its title and its text. A published version cannot be replaced either, on Maven Central or on `maven.framefork.org`. A mistake always needs a new version.

The examples below release version `0.8.0` of this repository and continue with `0.9.0`. [Releasing the libraries](#releasing-the-libraries) describes what differs for them.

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

**The version has to follow one that is released already,** which means that it has a tag `vX.Y.Z`: one of the three numbers is one higher, and the numbers after it are 0. After `0.7.3` that is `0.7.4`, `0.8.0` or `1.0.0`. Every released version counts, not only the newest, so a library can still release from a branch for an older line. The first version of a new library has to start with 0, for example `0.1.0`. If the version does not fit, the job Prepare or Build stops before anything is built, and says which versions are possible.

It does not matter which version `gradle.properties` has. For example, to release the patch `0.7.4` while `main` has `version=0.8.0-SNAPSHOT`, use `-f version=0.7.4 -f nextVersion=0.8.0`; the file then stays as it is. The patch contains everything that is on `main`.

Find the run and wait for it:

```bash
gh run list --repo framefork/framefork-gradle-plugins --workflow release.yml --limit 1
gh run watch <run-id> --repo framefork/framefork-gradle-plugins --exit-status
```

The workflow has these jobs. A run shows the jobs of the other target as skipped.

| Job | What it does | What it may do |
| --- | --- | --- |
| Prepare | Checks the versions and `deploy-to`, and decides whether the run makes the release or only deploys an existing one, see [A new run for a released version](#a-new-run-for-a-released-version) | Read the repository |
| Build | Runs `./gradlew publish` and checks the result against the rules of Maven Central | Read the repository. It runs the project's code, so it gets no secret |
| Check the access to the Maven repository | `maven-framefork-org` only. Makes the token that the last job needs, and throws it away. So a missing value stops the release before anything is public | Use the key of the GitHub App |
| Check the access to Maven Central | `maven-central` only. Checks that the two secrets of the Central Portal have values, before anything is public | Read the two secrets |
| Sign | Signs every file with the framefork key | Use the signing key |
| Attest and release | Packs the zip, attests it and every file in it, tags the commit and creates the GitHub release | Write to the repository and attest |
| Bump to the next snapshot version | Pushes `version=<nextVersion>-SNAPSHOT` to the branch, unless the branch has it already | Write to the repository |
| Open the pull request in the Maven repository | `maven-framefork-org` only. Checks the release again, and opens the draft pull request with its record | Push branches and open pull requests in `framefork/maven.framefork.org`, as the GitHub App |
| Deploy to Maven Central | `maven-central` only. Downloads the zip from the GitHub release, checks it against the digest of the release and its attestation, uploads it to the Central Portal and waits up to 60 minutes until Maven Central has published it | Use the token of the Central Portal. It checks out nothing |

### If a job fails

Read the error first. As long as there is no GitHub release for the version, nothing is public.

| What failed | What to do |
| --- | --- |
| Prepare or Build | Fix the cause, push the fix, and start a new run with the same version. If only a download failed, for example with 429, choose "Re-run failed jobs" |
| Check the access to the Maven repository, or to Maven Central | Fix the secret or the variable that the message names, or the secrets that the caller passes, and choose "Re-run failed jobs" |
| Sign | Fix the cause, for example the secret, and choose "Re-run failed jobs" |
| Attest and release, because the tag or the release exists with other contents | Release a new version. The run changed nothing |
| Attest and release, for any other reason | Choose "Re-run failed jobs". It uses the same signatures, so the zip stays the same. If the release exists already, the job skips what is done |
| Bump | The release is out and good. Choose "Re-run failed jobs". If a rule of the repository refuses the push, change `version` in `gradle.properties` by hand |
| Open the pull request | The release is out and good. Read the message, and choose "Re-run failed jobs". If that does not help, open the pull request yourself, as the [README there](https://github.com/framefork/maven.framefork.org#publish-a-version) describes |
| Deploy to Maven Central | The release is out and good, but not on Maven Central yet. See [If a release to Maven Central fails](#if-a-release-to-maven-central-fails) |
| Any job, because someone canceled the run | Choose "Re-run failed jobs". If the job "Attest and release" was canceled, look for a draft release of this version on the releases page and delete it |

**Prefer "Re-run failed jobs".** It takes the signed files of the run, so the zip stays the same. "Re-run all jobs" and a new run work too: before the release exists they build and sign again, which gives another zip but does no harm; after the release exists they only deploy it, as the next section describes. Such a deploy-only run does not bump the version, so when the job Bump failed, use "Re-run failed jobs".

If the job cannot create the release although everything before it worked, create it by hand within 30 days, with the zip that the run has kept. Your `gh` login needs the scope `workflow` if workflow files on the default branch have changed since:

```bash
gh run download <run-id> --repo framefork/framefork-gradle-plugins --name maven-repository
sha=$(gh run view <run-id> --repo framefork/framefork-gradle-plugins --json headSha --jq .headSha)
gh release create v0.8.0 maven-repository.zip --repo framefork/framefork-gradle-plugins --target "$sha" --title v0.8.0 --notes 'Release notes follow.'
```

This works only if the step "Attest the zip and every file in it" was successful: without the attestation, the Maven repository refuses the release, and the deploy to Maven Central refuses the zip. Then set the next version in `gradle.properties` by hand, and deploy the release with a new run from its tag, as the next section describes.

GitHub keeps the files of a run for 30 days, the signed ones included, and every GitHub user can download them. So a version that you give up after the job Sign is not secret.

### A new run for a released version

A new run for a version whose GitHub release exists does not release it again. If the tag `v<version>` is on the commit of the run, and its release is immutable and has exactly `maven-repository.zip`, the job Prepare chooses "deploy only". The run then skips the build, the signing, the release and the bump, and only deploys the zip of the release again, after checking it against its attestation. Every other case fails in Prepare, before anything changes: the tag on another commit, a tag without a published release, a mutable release, or a release with other files.

The version bump has moved the branch after the release, so start such a run from the tag, not from the branch. `nextVersion` is not used, but has to be given:

```bash
gh workflow run release.yml --repo framefork/framefork-gradle-plugins --ref v0.8.0 -f version=0.8.0 -f nextVersion=0.9.0
```

Use it when "Re-run failed jobs" is not possible any more, for example after GitHub's re-run window has closed, or when you want a fresh log.

### The version bump

The action [`bump-snapshot-version`](.github/actions/bump-snapshot-version/action.yml) pushes the next version to the branch that the release runs from. If someone pushed to that branch at the same time, it starts over from the new head, up to 5 times.

- If the branch already has the next version, it does nothing.
- If the branch has another version than the released commit, it fails without a change. Someone changed the version during the release, and you decide what it should be.

### Secrets

The workflow takes these secrets, and reads one variable of the framefork organization. Their names say what a secret is, not which tool reads it. The caller maps its own secrets to them, and the workflow gives each one to the step that needs it under the name that step reads:

- `GPG_SECRET_KEY` and `GPG_PASSPHRASE` in the job Sign, for both targets. The callers pass the organization secrets `JRELEASER_GPG_SECRET_KEY` and `JRELEASER_GPG_PASSPHRASE`, whose names come from the time when the libraries released with JReleaser.
- `RELEASE_APP_PRIVATE_KEY` and the variable `RELEASE_APP_CLIENT_ID`, for `maven-framefork-org` only. They belong to the GitHub App `release-maven-framefork-org`. It is installed only on `framefork/maven.framefork.org`, and cannot merge there. If its key leaks, make a new one and store it; no release is affected.
- `MAVENCENTRAL_USERNAME` and `MAVENCENTRAL_TOKEN`, the user token of the Central Portal, for `maven-central` only. Only the job "Deploy to Maven Central" and the check of their values get them. The libraries pass the organization secrets `JRELEASER_MAVENCENTRAL_USERNAME` and `JRELEASER_MAVENCENTRAL_TOKEN`.

Everything else uses the token that GitHub makes for each job. No job with code of the project gets a secret.

The caller [`release.yml`](.github/workflows/release.yml) names the fingerprint of the key, and the job Sign stops if the secret is another key.

## 2. Check the GitHub release

```bash
gh release view v0.8.0 --repo framefork/framefork-gradle-plugins --json isImmutable,targetCommitish,assets --jq '{isImmutable, targetCommitish, assets: [.assets[].name]}'

gh release download v0.8.0 --repo framefork/framefork-gradle-plugins --pattern maven-repository.zip
gh attestation verify maven-repository.zip --repo framefork/framefork-gradle-plugins \
  --cert-identity https://github.com/framefork/framefork-gradle-plugins/.github/workflows/shared-maven-repository-release.yml@refs/heads/main
```

`isImmutable` has to be `true`, and `maven-repository.zip` has to be the only asset. The signer is the shared workflow at the ref that `release.yml` called it by, which is `main` for this repository; the notes of the release name the same one.

## 3. Publish it

The last job of the workflow has opened a draft pull request in [framefork/maven.framefork.org](https://github.com/framefork/maven.framefork.org/pulls). The summary of the run has the link. Its "Files changed" has to show exactly one new file, the record of this version. Mark the pull request as ready and merge it. **This publishes the version for good.**

Then check that the plugin is there:

```bash
curl -fsS -o /dev/null -w '%{http_code}\n' \
  https://maven.framefork.org/org/framefork/build/org.framefork.build.gradle.plugin/0.8.0/org.framefork.build.gradle.plugin-0.8.0.pom
```

## 4. Write the changelog

The workflow creates the release with the placeholder "Release notes follow." and the commands that check its zip. Replace the text with notes for the people who use the plugins. This is possible at any time, also on an immutable release. If the workflow files on `main` have changed since the release, your `gh` login needs the scope `workflow` (`gh auth refresh -s workflow`), otherwise GitHub answers 404:

```bash
gh release edit v0.8.0 --repo framefork/framefork-gradle-plugins --notes-file RELEASE_NOTES.md
```

Good notes describe **what changed for a consumer**: new or changed `framefork { }` knobs, new conventions or behavior, and everything that needs an action on an upgrade. See the [notes of `v0.1.0`](https://github.com/framefork/framefork-gradle-plugins/releases/tag/v0.1.0) for an example.

## Releasing the libraries

A library calls the shared workflow from its own `.github/workflows/release.yml`, pinned to a release tag of this repository, with `deploy-to: maven-central`:

```yaml
name: Release

on:
  workflow_dispatch:
    inputs:
      version:
        description: 'Release version'
        required: true
      nextVersion:
        description: 'Next version after release (-SNAPSHOT will be added automatically)'
        required: true

permissions: {}

jobs:
  release:
    uses: framefork/framefork-gradle-plugins/.github/workflows/shared-maven-repository-release.yml@v<version>
    permissions:
      actions: read
      attestations: write
      contents: write
      id-token: write
    with:
      version: ${{ inputs.version }}
      next-version: ${{ inputs.nextVersion }}
      java-version: '25'
      signing-key: E8457D2A038F2D3DAA2994120FDC1B69A9BFA044
      deploy-to: maven-central
    secrets:
      GPG_SECRET_KEY: ${{ secrets.JRELEASER_GPG_SECRET_KEY }}
      GPG_PASSPHRASE: ${{ secrets.JRELEASER_GPG_PASSPHRASE }}
      MAVENCENTRAL_USERNAME: ${{ secrets.JRELEASER_MAVENCENTRAL_USERNAME }}
      MAVENCENTRAL_TOKEN: ${{ secrets.JRELEASER_MAVENCENTRAL_TOKEN }}
```

- Set `java-version` to the JDK of the library, the `jdkVersion` in its `framefork { }` block.
- **Grant all four permissions,** for both targets. GitHub refuses to start a called workflow if one of its jobs asks for a permission that the caller does not grant, even a job that would be skipped.
- **Pass the secrets by name,** not with `secrets: inherit`, so that the workflow gets only those it needs.
- **`uses:` has to end in a version tag of this repository,** `@v<version>`, not a commit hash or a branch. The job "Deploy to Maven Central" accepts only a zip that the shared workflow attested when it was called by such a tag, so the job Build stops before it builds otherwise.
- The [rules for the two versions](#1-run-the-release-workflow), [the failures](#if-a-job-fails) and [new runs](#a-new-run-for-a-released-version) are the same as for this repository. Use `framefork/<library>` in the commands, and check the zip of a release by the signer that the deploy accepts:

```bash
gh attestation verify maven-repository.zip --repo framefork/<library> --source-digest <commit of the release> --deny-self-hosted-runners \
  --cert-identity-regex '^https://github\.com/framefork/framefork-gradle-plugins/\.github/workflows/shared-maven-repository-release\.yml@refs/tags/v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$'
```

**The library needs immutable releases switched on before its first release through this workflow.** Switch them on in the settings of the repository, under Releases, or with `gh api -X PUT repos/framefork/<library>/immutable-releases`, and check with `gh api repos/framefork/<library>/immutable-releases`. Without the setting, GitHub makes a release whose zip and tag can still be replaced, and the job "Deploy to Maven Central" refuses to upload it, in every run: no mutable release reaches Maven Central. Switching the setting on later does not lock that release, so release a new version then. With the setting on, the rules from [the start of this file](#releasing) apply:

- A file that a release misses cannot be added later. Release a new version.
- A deleted release uses up its version number for good. GitHub never accepts its tag again.
- Switching the setting on does not lock the releases that exist already. GitHub locks an old release as soon as someone edits it, for example its text.

**A branch for an older line needs the same files in `.github/workflows/` as the default branch.** GitHub refuses a release of a commit that adds or changes one. The workflow checks that before it builds and once more before it creates the release. Copy changes of these files to the older branch too.

### Upgrading a library

When a new version of this repository is released, upgrade a library in one pull request that bumps both to that version:

- `id("org.framefork.build") version "X.Y.Z"` in `settings.gradle.kts`;
- the `@vX.Y.Z` tag of every shared workflow that `.github/workflows/` calls, `release.yml` included.

Then the library builds with the conventions and releases with the workflow of the same version.

### Switching a library from shared-jreleaser-release.yml

[`shared-jreleaser-release.yml`](.github/workflows/shared-jreleaser-release.yml) is deprecated. It stays for the libraries that still call it at an older tag, such as testing-snapshots. To switch a library:

- Rename `.github/workflows/jreleaser-release.yml` to `release.yml`, and replace its job with the one above. It passes the same organization secrets as before, under the names of this workflow.
- Delete `jreleaser.yml`, and the `jreleaser=` line of `.sdkmanrc`.
- Switch on immutable releases, as above.

The secrets `JRELEASER_GPG_KEYNAME`, `JRELEASER_GPG_PUBLIC_KEY` and `JRELEASER_GITHUB_TOKEN` are not used by this workflow.

### If a release to Maven Central fails

If only the job "Deploy to Maven Central" failed, the GitHub release is complete and locked, and only Maven Central is missing. Read the error, and look at the [deployments in the Central Portal](https://central.sonatype.com/publishing/deployments). The deployment is named `<library>-<version>`.

| What the job says | What to do |
| --- | --- |
| Maven Central is not available | Nothing was uploaded. Choose "Re-run failed jobs" when [status.maven.org](https://status.maven.org) is green again |
| The release is not immutable | Nothing was uploaded. Switch on immutable releases in the settings of the repository, under Releases, and release a new version |
| The zip does not have the digest of the release, or its attestation does not verify | Nothing was uploaded. Do not deploy this release; find out how the zip or the release changed. The job prints what it verified and the message of `gh`. A zip attested while `uses:` named a branch or a commit hash never verifies: release a new version with `@v<version>` |
| The Portal did not say whether a POM is published | Nothing was uploaded. Usually an outage or a wrong token: fix the cause, and choose "Re-run failed jobs" |
| Only some of the POMs are on Maven Central | Nothing was uploaded. An earlier deployment is probably still publishing: wait until the Portal shows it as published or failed, and then choose "Re-run failed jobs" |
| The upload failed | Look in the Portal whether a deployment exists anyway. If one is publishing, wait for it. If one has failed, drop it. Then choose "Re-run failed jobs" |
| The Portal refused the deployment | The job prints the errors of the Portal. This zip cannot be published: drop the deployment in the Portal, and release a new version. The GitHub release stays, without Maven Central |
| The deployment was not published within 60 minutes | Wait until the Portal shows it as published or failed. Then choose "Re-run failed jobs": it finds the version published and uploads nothing. If it failed, continue with the row above |

"Re-run failed jobs" repeats only the deploy, with the zip of the release, and never builds or signs again. After GitHub's re-run window, or in a new run, start the release [from its tag](#a-new-run-for-a-released-version) instead. Both ask the Portal first, and upload nothing if every POM of the version is published already.

### Releasing to maven.framefork.org

A library can also use `deploy-to: maven-framefork-org`, as this repository does. Then the caller passes `RELEASE_APP_PRIVATE_KEY` in place of the two `MAVENCENTRAL_*` secrets, and:

- The library needs an entry in `libraries.toml` of [framefork/maven.framefork.org](https://github.com/framefork/maven.framefork.org#add-a-library-or-an-artifact) first. Without it, the GitHub release is made, and only the last job fails. Add the entry then, and choose "Re-run failed jobs".
- **`uses:` has to end in a version tag of this repository,** `@v<version>`, not a commit hash or a branch: the Maven repository refuses such a release, so the job Build stops before it builds.
- **Releases can only come from the default branch of the library.** The Maven repository refuses every other branch, and the job Build therefore stops before it builds. To release from a maintenance branch, the check in [framefork/maven.framefork.org](https://github.com/framefork/maven.framefork.org) has to allow that branch first. Do not create such a release by hand: it could not be published.

## Adding the zip to an old release

The releases made before this workflow had no `maven-repository.zip`. It was added by hand to the releases of this repository up to `v0.7.3` on 2026-12-17, and to those of the libraries on 2026-12-21. Such a zip is a copy of the files on Maven Central, not a product of the release workflow. To add it to another old release:

1. Download every file of the version from `https://repo1.maven.org/maven2/` into an empty directory, in the Maven layout, for every module of the version.
2. Pack them, with the zip outside of that directory:

   ```bash
   python3 -I .github/actions/pack-maven-repository/pack.py <directory> <version> maven-repository.zip jreleaser
   ```

   Pass `jreleaser` if the `.asc` files start with `-----BEGIN PGP MESSAGE-----`, the armor that JReleaser wrote. Pass `true` if they start with `-----BEGIN PGP SIGNATURE-----`. The value `jreleaser` exists only to pack a version from Maven Central again; the release workflow always packs with `true`.
3. Unzip the zip, and compare every file with the file on Maven Central. The zip has to hold every module of the version.
4. Verify every `.asc` with `gpgv`, against a keyring with only the key that signed the version.
5. Upload the zip, and append the notes line:

   ```bash
   gh release upload v<version> maven-repository.zip --repo framefork/<repo>
   gh release view v<version> --repo framefork/<repo> --json body --jq .body > notes.md
   echo '`maven-repository.zip` was added on <date>. It was repacked from the files on Maven Central and is identical to them; it was not built by the release workflow.' >> notes.md
   gh release edit v<version> --repo framefork/<repo> --notes-file notes.md
   ```

**Only a release that is still mutable can take the zip,** which means one created before immutable releases were switched on. The upload alone leaves it mutable. The edit of the notes locks it, and GitHub then creates its release attestation, which `gh release verify v<version> --repo framefork/<repo>` checks. After that, the zip cannot change, so check it before the upload.

The zip has no attestation from the release workflow. The job "Deploy to Maven Central" and `maven.framefork.org` therefore do not accept it as a release zip.

## The other shared workflows

The other `shared-*.yml` workflows hold the build, the dependency submission and the publishing of test results. They work the same way; their inputs are described in the files. A caller has to grant every permission that the jobs of the shared workflow ask for.

### The mirror of Maven Central

The build and the dependency submission ask [Google's public mirror](https://storage-download.googleapis.com/maven-central/index.html) before Maven Central, because Maven Central answers some requests from GitHub's runners with 429. Google does not support the mirror officially.

- **The mirror comes right before Maven Central or the Plugin Portal,** whichever the settings of the build declare first. A build that declares neither in its settings does not use the mirror. The same is true for repositories declared in `build.gradle.kts`, and for a Gradle version older than 9.3.
- **A private repository has to come before Maven Central.** A `content` filter on Maven Central does not apply to the mirror. `exclusiveContent` does.
- **If the mirror refuses a request or is down, Gradle asks Maven Central.** If it serves the POM of a module but not the jar, the build fails, because Gradle takes both from the same repository. Run the job again.
- **The release workflows use neither the mirror nor the caches.** They download everything from Maven Central, so a 429 can fail the job Build. Nothing is public then: choose "Re-run failed jobs".

To switch the mirror off without a release, set the [configuration variable](https://docs.github.com/en/actions/reference/workflows-and-actions/variables) `FRAMEFORK_MAVEN_CENTRAL_MIRROR` of the organization or of one repository to `off`. Any other value leaves the mirror on.

- New workflow runs read it. A job that is already running does not.
- **Pull requests from forks keep the mirror.** GitHub [does not pass configuration variables to them](https://github.com/orgs/community/discussions/44322).
- A workflow that uses `setup-gradle-build` directly has to set the environment variable itself: `FRAMEFORK_MAVEN_CENTRAL_MIRROR: ${{ vars.FRAMEFORK_MAVEN_CENTRAL_MIRROR }}` under `env`.

To switch it off for forks too, set `MIRROR_URL` in [`setup-gradle-build`](.github/actions/setup-gradle-build/action.yml) to an empty value, release this repository, and upgrade the libraries.
