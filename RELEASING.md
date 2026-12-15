# Releasing

Releases go to **Maven Central** via [JReleaser](https://jreleaser.org/), driven by the `jreleaser-release` GitHub Actions workflow. You trigger the workflow and then write the changelog; everything else runs in CI. Each step below says exactly what to run and how to confirm it worked, so either a person or an automated agent can follow it without prior context.

## Before releasing

- **Release only a commit that has already passed CI.** A released version is immutable on Maven Central, so never release an unverified or a red commit. The commit being released is the current `HEAD` of `main`; it must be pushed and the `Run Checks via Gradle` workflow must be **green for that exact SHA**:

  ```bash
  # the SHA that will be released
  git rev-parse origin/main

  # the latest CI run on main — its headSha must equal the SHA above, and conclusion must be "success"
  gh run list --repo framefork/framefork-gradle-plugins --workflow gradle-build.yml \
    --branch main --limit 1 --json headSha,status,conclusion
  ```

  If the SHAs don't match, or `status` isn't `completed`, or `conclusion` isn't `success`, **do not release** — push/fix and wait for a green run first.

- The `JRELEASER_*` secrets (GPG key + passphrase, Maven Central token, GitHub token) are configured as **framefork organization** secrets, visible to public repositories — nothing to set per release.

- **Merge nothing into the branch until the release has finished.** GitHub puts the release tag on the head of the branch, at the end of the release. A commit that is merged meanwhile ends up in the tag, but not in the released artifacts.

## 1. Trigger the release workflow

Choose the release version and the next development version, then dispatch the workflow:

```bash
gh workflow run jreleaser-release.yml \
  --repo framefork/framefork-gradle-plugins \
  -f version=0.2.0 \
  -f nextVersion=0.3.0
```

- `version` — the version to release. No `-SNAPSHOT` (Maven Central rejects snapshots, and released versions cannot be overwritten).
- `nextVersion` — the next development version. After a successful release the workflow bumps `gradle.properties` to `<nextVersion>-SNAPSHOT` and pushes that commit to `main`.

The workflow builds and stages the artifacts, then JReleaser signs them, deploys the plugin and its marker artifacts to Maven Central, creates a `v<version>` GitHub release, and pushes the version bump.

### The version bump after the release

The bump is the composite action [`.github/actions/bump-snapshot-version`](.github/actions/bump-snapshot-version/action.yml). It fetches `main`, changes `version=<version>-SNAPSHOT` in `gradle.properties` to `<nextVersion>-SNAPSHOT`, commits as `Framefork BOT` and pushes. If someone pushed to `main` while the release ran, the push is rejected and the action starts over from the new `main`, up to 5 attempts with a growing pause between them.

- If `main` already has `<nextVersion>-SNAPSHOT`, the action does nothing, so it never adds a second bump commit.
- If `main` has any other version, the action fails without changing anything: someone changed the version by hand, and you have to decide what it should be.
- If all attempts fail, the release itself is already out: [finish it by hand](#if-the-release-fails-halfway).

The checkout step sets `persist-credentials: false`, so no token is in `.git/config` while Gradle and JReleaser run. Only the bump step gives git the `JRELEASER_GITHUB_TOKEN`, which has to be allowed to push to the branch: its `GIT_CONFIG_*` environment variables add a credential helper that reads the token from the step's environment. The action's tests are `.github/actions/bump-snapshot-version/test.sh`, which CI runs together with shellcheck.

## 2. Watch it finish

```bash
# find the run that was just started, then watch it to completion
gh run list --repo framefork/framefork-gradle-plugins --workflow jreleaser-release.yml --limit 1
gh run watch <run-id> --repo framefork/framefork-gradle-plugins --exit-status
```

Then confirm the artifacts:

```bash
# the plugin marker POM is live on Central (200 = published; 404 right after release is normal, Central sync lags — retry shortly)
curl -s -o /dev/null -w "%{http_code}\n" \
  "https://repo1.maven.org/maven2/org/framefork/build/org.framefork.build.gradle.plugin/0.2.0/org.framefork.build.gradle.plugin-0.2.0.pom"

# the GitHub release exists
gh release view v0.2.0 --repo framefork/framefork-gradle-plugins
```

### If the release fails halfway

First find out how far it got: run the two checks above. Also look at the [deployments on Central](https://central.sonatype.com/publishing/deployments), where an upload can still be in progress.

- **Nothing is on Central, and no deployment is in progress:** fix the cause and start a new release of the same version.
- **The artifacts are on Central:** do not re-run the job. JReleaser refuses to deploy a version that Central already has, so a re-run never gets to the GitHub release and the version bump. Finish by hand, and skip the steps that are already done:

  1. Tag the commit that was released, which is the one the workflow run shows:

     ```bash
     sha=$(gh run view <run-id> --repo framefork/framefork-gradle-plugins --json headSha --jq .headSha)
     git fetch origin
     git tag v0.2.0 "$sha"
     git push origin v0.2.0
     ```

  2. Create the GitHub release:

     ```bash
     gh release create v0.2.0 --repo framefork/framefork-gradle-plugins --verify-tag --title v0.2.0 --generate-notes
     ```

  3. Set `version=<nextVersion>-SNAPSHOT` in `gradle.properties`, commit it and push it to `main`.

## 3. Write the changelog

JReleaser fills the GitHub release body with raw commit subjects — replace it with human-readable release notes. Write the notes to a file, then update the release:

```bash
gh release edit v0.2.0 --repo framefork/framefork-gradle-plugins --notes-file RELEASE_NOTES.md
```

Good notes describe **what changed for a consumer** — new or changed `framefork { }` knobs, new conventions or behavior, and anything that requires action to upgrade — not the internal commit list. See the [`v0.1.0` notes](https://github.com/framefork/framefork-gradle-plugins/releases/tag/v0.1.0) for the shape.

## Releasing the other framefork repositories

The release job is the reusable workflow [`.github/workflows/shared-jreleaser-release.yml`](.github/workflows/shared-jreleaser-release.yml); its header lists what a repository needs for it. Another repository calls it from its own `.github/workflows/jreleaser-release.yml`, pinned to a release tag of this repository:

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
  contents: read

jobs:
  release:
    uses: framefork/framefork-gradle-plugins/.github/workflows/shared-jreleaser-release.yml@<tag>
    with:
      version: ${{ inputs.version }}
      next-version: ${{ inputs.nextVersion }}
    secrets: inherit
```

The other `shared-*.yml` workflows hold the build, the dependency submission and the publishing of test results. They work the same way; their inputs are described in the files. A caller has to grant every permission that the jobs of the shared workflow ask for.
