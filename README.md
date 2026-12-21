# framefork-gradle-plugins

Opinionated Gradle **convention plugins** for the [Framefork](https://github.com/framefork) family of JVM libraries. A single settings plugin that a consumer applies with a version, after which every module gets uniform build, static-analysis, test and publishing conventions — with no per-module tool versions or copy-pasted `buildSrc`.

## What it gives you

Apply one plugin and every library module gets, consistently:

- **Java toolchain model** — compile on a modern JDK, emit older-`--release` bytecode, run tests on a configurable JDK (compile-modern / target-old / test-anywhere).
- **Static-analysis strictness** — [Error Prone](https://errorprone.info/) + [NullAway](https://github.com/uber/NullAway) in JSpecify mode (`onlyNullMarked` + `jspecifyMode`), with `@NullMarked` `package-info` generation, over `-Werror`.
- **Tests** — JUnit Jupiter 6 on the JUnit Platform + readable [test-logger](https://github.com/radarsh/gradle-test-logger-plugin) output, with stray JUnit 4 substituted away.
- **Publishing** — `maven-publish` staging with a full POM, sources and javadoc jars (for published library modules).
- **Javadoc** — doclint without the `missing` group (no `warning: no comment` noise; broken HTML and links still fail), and no bundled web fonts on JDK 23+ javadoc.
- **Kotlin** — applied automatically only to modules that actually contain Kotlin sources.

## Usage

In the consumer's `settings.gradle.kts`:

```kotlin
pluginManagement {
    repositories {
        maven {
            name = "framefork"
            url = uri("https://maven.framefork.org")
            content { includeGroupAndSubgroups("org.framefork.build") }
        }
        gradlePluginPortal()
        mavenCentral()
    }
}

plugins {
    id("org.framefork.build") version "0.11.0"
}

framefork {
    minJavaVersion = 17    // --release bytecode target (the minimum Java a consumer needs)
    jdkVersion = 21        // compile/build toolchain (>= 21); override per-invocation with -Pjdk.version
    // testsJdkVersion = 21 // test-runtime JDK; defaults to the resolved jdkVersion; override with -Ptests.jdk.version
    // jspecifyMode = true  // NullAway JSpecify mode (default on)
}
```

The plugins are published on `https://maven.framefork.org`. Versions up to 0.7.3 are on Maven Central too. Keep the `content` filter: it stops Gradle from asking that server for anything but these plugins.

**Upgrade the plugin and the shared workflows together.** A framefork library also calls the shared workflows of this repository, pinned to a release tag such as `@v0.11.0`. When a new version of this repository is released, bump `org.framefork.build` in `settings.gradle.kts` and the `@vX.Y.Z` tag of every shared workflow in `.github/workflows/` to that version, in one pull request. See [Upgrading a library](RELEASING.md#upgrading-a-library).

The settings plugin discovers subprojects under `modules/` (published libraries) and `testing/` (internal test modules), so each module only declares which convention it wants — **version-less**, because the settings plugin puts them on the classpath:

```kotlin
// modules/foo/build.gradle.kts — a published library module
plugins {
    id("org.framefork.build.library-published")
}
```

```kotlin
// testing/bar/build.gradle.kts — an internal/test-only module (everything above, minus publishing)
plugins {
    id("org.framefork.build.library-internal")
}
```

A module whose classes carry Google [`@AutoService`](https://github.com/google/auto/tree/main/service) adds the version-less `org.framefork.build.auto-service` feature plugin **after** its `library-*` plugin; it wires the annotation (`compileOnly`) and its processor (`annotationProcessor`) with no versions:

```kotlin
// modules/foo/build.gradle.kts — a module that registers services via @AutoService
plugins {
    id("org.framefork.build.library-published")
    id("org.framefork.build.auto-service")
}
```

**Kotlin modules** need one thing more. The base wiring is javac's `annotationProcessor`, which only processes **Java** sources — `@AutoService` on a *Kotlin* class generates nothing through it (it fails open, silently). So a Kotlin module also applies a Kotlin annotation-processing backend, and `auto-service` wires the auto-service processor onto whichever one it finds (order-independent). Prefer **KSP** — it needs a version that supports your Kotlin (KSP is not on the suite's classpath, unlike the `kotlin("…")` companions):

```kotlin
// KSP (preferred) — pick a KSP release that supports the suite's bundled Kotlin 2.4.21
plugins {
    id("org.framefork.build.library-published")
    id("com.google.devtools.ksp") version "2.3.16"
    id("org.framefork.build.auto-service")
}
```

```kotlin
// kapt (fallback) — resolves version-less off the suite classpath
plugins {
    id("org.framefork.build.library-published")
    kotlin("kapt")
    id("org.framefork.build.auto-service")
}
```

If a Kotlin module applies `auto-service` but neither backend, the build still succeeds but warns that `@AutoService` on its Kotlin classes registers nothing — see [Troubleshooting](docs/troubleshooting.md#autoservice-on-kotlin-classes-generates-no-service-entries).

That's the whole consumer surface. No error-prone/nullaway/jspecify/auto-service versions, no `buildSrc`, no repeated toolchain wiring.

### Accept only plugins signed by framefork

Gradle plugins run code in your build. Two files make Gradle refuse a plugin of the group `org.framefork.build` that is not signed with framefork's key:

1. Copy [`verification-metadata.xml`](docs/consumer/verification-metadata.xml) and [`verification-keyring.keys`](docs/consumer/verification-keyring.keys) into the directory `gradle/` of your repository.
2. Compare the fingerprint of the key with `E845 7D2A 038F 2D3D AA29 9412 0FDC 1B69 A9BF A044`:

   ```bash
   gpg --show-keys --with-fingerprint gradle/verification-keyring.keys
   ```

3. Add this line to `gradle.properties`, so that the log says why Gradle refused a file:

   ```properties
   org.gradle.dependency.verification.console=verbose
   ```

The files exempt every other dependency from the check, so you do not have to maintain them. **The check needs the `content` filter from above:** without it, the server could also deliver other libraries, and nothing would check those. **Never run Gradle with `--write-verification-metadata`**, and do not let Renovate do it; see [Troubleshooting](docs/troubleshooting.md#dependency-verification-failed-for-orgframeforkbuild).

## The `framefork { }` knobs

| Knob | Default | Meaning |
| --- | --- | --- |
| `minJavaVersion` | `17` | `--release` bytecode target — the minimum Java a consumer of the library needs. |
| `jdkVersion` | `21` | The JDK the compiler runs on (must be ≥ 21 for Error Prone). Overridable with `-Pjdk.version=NN`. |
| `testsJdkVersion` | = resolved `jdkVersion` | The JDK the tests execute on. Overridable with `-Ptests.jdk.version=NN`. |
| `jspecifyMode` | `true` | Whether NullAway runs in JSpecify generics mode. |
| `sequentialTests` | `true` | Run at most one test JVM at a time across all modules — mutual exclusion, not ordering. Set to `false` to let test JVMs run in parallel across modules. |
| `dependencyLocking` | `false` | Lock all configurations (LockMode `DEFAULT`) and provide the `resolveAndLockAll` maintenance task — see [Troubleshooting](docs/troubleshooting.md#dependency-locking). |

Compilation always runs on a modern `jdkVersion` (so current Error Prone works) and emits `--release minJavaVersion` bytecode, so the same artifact is portable across JDKs. Testing across multiple JDKs is a CI-matrix concern — set `-Ptests.jdk.version` per matrix cell; the plugin models a single scalar, not a list.

## Requirements

- **Gradle 9.0+** on the consumer side, with the **Gradle daemon running on JDK 21+** — the plugin's module metadata requires a 21+ JVM to resolve at all (on CI, keep a 21+ JDK as the last `setup-java` entry so it becomes the default `JAVA_HOME`).
- A JDK ≥ 21 available as a toolchain (plus whatever `testsJdkVersion` you target).

## Building this repo

```bash
./gradlew build                              # compile + unit + functional tests
./gradlew functionalTest -PtestedGradleVersion=9.0   # replay the functional suite against the consumer baseline
./gradlew publishToMavenLocal                # install locally to try against a consumer
```

To try an unreleased version against a real consumer without publishing, `publishToMavenLocal` here and add `mavenLocal()` to the consumer's `pluginManagement.repositories`.

## Documentation

- [Troubleshooting](docs/troubleshooting.md) — common adoption failures (annotation-library `-Werror` breaks, JDK-knob errors, javadoc doclint, Kotlin, dependency locking) and their fixes.
- [Design decisions](docs/design-decisions.md) — why the suite is built the way it is (distribution, structure, the JDK model, the strictness stack, config-cache safety).
- [Contributing](CONTRIBUTING.md) — building, testing, the codebase map, and the invariants a change must preserve.
- [Releasing](RELEASING.md) — the release procedure: running the workflow, publishing on `maven.framefork.org`, what to do when a job fails, the changelog, upgrading a library, and adding the zip to an old release.

## License

Released under the [Apache License 2.0](LICENSE).
