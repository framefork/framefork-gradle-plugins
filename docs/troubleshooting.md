# Troubleshooting

Real failures you may hit adopting `org.framefork.build`, and why. Most are the strict-by-default conventions doing their job — the fix is usually a small, correct change, not relaxing the plugin.

## `unknown enum constant When.MAYBE` / `TypeUseLocation.…`

A dependency's public API carries **jsr305** (`javax.annotation.Nullable` = `@Nonnull(When.MAYBE)`) or **Checker Framework** annotations, and NullAway's `acknowledgeRestrictiveAnnotations` forces javac to resolve those enums — which `-Werror` then fails on if the annotation library isn't on the compile classpath.

The plugin already provides `checker-qual` and `jsr305` as `compileOnly` (they cover the vast majority of annotated JVM libraries — Guava, Spring, Micrometer, Hibernate/hypersistence). If a **different** annotation library trips it, add that one `compileOnly` in the affected module. If it recurs widely, it's a candidate for bundling in the plugin.

## `framefork: minJavaVersion (N) must be <= jdkVersion (M)` (or `… <= testsJdkVersion (M)`)

A JDK-knob misconfiguration, caught up front by the plugin. The compile-once-test-many model requires:
- `minJavaVersion ≤ jdkVersion` — you can't emit `--release 25` bytecode from a JDK 21 toolchain (raw javac would say `error: release version N not supported`).
- `minJavaVersion ≤ testsJdkVersion` — bytecode compiled for a newer release can't run on an older test JVM (it would fail at test runtime with `UnsupportedClassVersionError`).

The plugin validates the **resolved** values, so `-Pjdk.version` / `-Ptests.jdk.version` overrides are checked too. Fix the `framefork { }` block or the override in your CI matrix so the pair named in the message holds. Defaults (17 / 21) are always safe; only overrides bite.

## javadoc fails with `self-closing element not allowed`, `reference not found` (or other doclint errors)

Every library module's `javadoc` task runs doclint with `-Xdoclint:all,-missing`: everything except the `missing` group. A public member without a doc comment is therefore fine (no `warning: no comment`), but a doc comment that is *wrong* still fails the task — malformed HTML (`<p/>` → `self-closing element not allowed`), a `{@link}` to something that doesn't exist (`reference not found`), and the rest of the `html`/`syntax`/`reference`/`accessibility` groups. `library-published` builds a `-javadoc.jar` from that task, so `publish` fails too. Fix the comment in the offending source. (A bad `@param` name never reaches javadoc: Error Prone's `InvalidParam` fails `compileJava` first.)

To get the `missing` warnings back in one module (e.g. a library that wants every public member documented), switch the suite's option off and pass your own:

```kotlin
tasks.javadoc {
    (options as CoreJavadocOptions).addBooleanOption("Xdoclint:all,-missing", false)
    (options as CoreJavadocOptions).addBooleanOption("Xdoclint:all", true)
}
```

On a JDK 23+ javadoc the plugin also passes `--no-fonts`, so the javadoc jar doesn't carry the ~4 MB of DejaVu web fonts javadoc bundles since JDK 23; the generated pages fall back to the browser's fonts. On an older javadoc the flag is left out (it would be an `invalid flag` there, and those versions bundle no fonts).

## New Error Prone findings after adopting (`PatternMatchingInstanceof`, `EffectivelyPrivate`, `VarWithPrimitive`, …)

The plugin ships **Error Prone 2.50**, which is stricter than older versions your repo may have used. Under `-Werror` these on-by-default checks fail the build — they're genuine improvements (pattern-matching `instanceof`, dropping meaningless `public`, etc.). Fix the code; don't disable the check. (The plugin deliberately does **not** turn on the opt-in style checks fleet-wide.)

## A real nullness bug — `[NullAway] … @Nullable … where @NonNull is required`

Working as intended: NullAway runs in JSpecify mode (`onlyNullMarked` + `jspecifyMode`) as an **error** on `compileJava`. Add `@org.jspecify.annotations.Nullable` where a value genuinely can be null, or refactor. Suppress (`@SuppressWarnings("NullAway")`) only for a real false positive, with a comment.

## `@NullMarked` / package-info

The plugin **generates** a JSpecify `@NullMarked` `package-info.java` for every package of the `main` source set — you don't write them. A hand-written `package-info.java` is respected and never overwritten. Only `main` is marked (NullAway is off on test / test-fixtures).

## Kotlin sources aren't being compiled

`org.jetbrains.kotlin.jvm` is applied **only when a module has `.kt`/`.kts` sources under `src/`**. A pure-Java module intentionally gets no Kotlin plugin. Companion Kotlin plugins are on the classpath, so a Kotlin module can apply them **version-less**: `plugins { id("org.framefork.build.library-published"); kotlin("plugin.serialization") }`.

## `@AutoService` on Kotlin classes generates no service entries

`org.framefork.build.auto-service`'s base wiring is javac's `annotationProcessor`, which only processes **Java** sources — so `@AutoService` on a **Kotlin** class registers nothing through it, silently. The plugin warns when a Kotlin module applies `auto-service` but no Kotlin annotation-processing backend:

> `org.framefork.build.auto-service: '<module>' has Kotlin sources but no Kotlin annotation-processing backend (KSP or kapt) is applied …`

Fix: apply a backend alongside `auto-service`. **KSP** is preferred — it needs a version that supports your Kotlin (it's not on the suite's classpath): `id("com.google.devtools.ksp") version "<version>"` (e.g. `2.3.16` for the suite's Kotlin 2.4.21; since 2.3.0, KSP versions no longer carry a Kotlin version). As a fallback, **kapt** resolves version-less off the suite classpath: `kotlin("kapt")`. The plugin then wires the auto-service processor onto whichever it finds, order-independent. Two caveats: the KSP processor (`auto-service-ksp`) does **not** merge hand-written `META-INF/services` files, only classes it processes; and with kapt, never set `keepJavacAnnotationProcessors = true` — it re-runs the processor over the Java sources and duplicates service entries.

## Dependency locking

Locking is opt-in: set `framefork { dependencyLocking = true }`. Then generate the lockfiles once and commit them:

```bash
./gradlew resolveAndLockAll --write-locks --no-configuration-cache
```

`--no-configuration-cache` is required — `resolveAndLockAll` is a maintenance task that resolves configurations at execution time and is intentionally not CC-compatible. It does **not** taint your normal build's config cache. Re-run it (and commit the diff) whenever dependencies change; a CI job that regenerates and `git diff --exit-code`s the lockfiles keeps them honest.

## `Dependency requires at least JVM runtime version 21. This build uses a Java 17 JVM.`

The plugin's published Gradle module metadata declares `org.gradle.jvm.version = 21`, so the **Gradle daemon itself must run on JDK 21+** to even put the plugin on the buildscript classpath — this is independent of `minJavaVersion` and of which JDKs your toolchains/tests use, and it fails before any of your build logic runs. On CI this typically means the `setup-java` step's default `JAVA_HOME` is too old: with a multi-version `java-version:` list, the **last** entry becomes the default the daemon runs on — keep a 21+ JDK last. This has bitten three different workflow types during rollout (build matrices, dependency-submission jobs, anything else that runs `./gradlew`).

## `Dependency verification failed` for `org.framefork.build`

Gradle downloaded a plugin file that is not signed with framefork's key, or it got no signature. The check comes from `gradle/verification-metadata.xml`, see the [README](../README.md#accept-only-plugins-signed-by-framefork). With `org.gradle.dependency.verification.console=verbose` in `gradle.properties`, the log names the cause:

- `Artifact was signed with key '…' but it wasn't found in any key server`, or `… but the key isn't in your trusted keys list`: another key signed the file.
- `… but signature didn't match`: the file was changed after it was signed.
- `checksum is missing from verification metadata`: the file has no signature, or Gradle could not download it.

**Treat the first two as a possible attack.** Do not use the plugin, and report it to the maintainers.

**Do not follow Gradle's advice to update `verification-metadata.xml`, and never run Gradle with `--write-verification-metadata`.** It adds the checksum of the refused file to `verification-metadata.xml`, and from then on every build accepts that file, whoever signed it. Renovate runs this command by itself when the file exists, so do not use Renovate in such a repository, and refuse a pull request that adds entries to the file.

Gradle keeps a refused file in its cache. When the server delivers the right file again, run the build once with `--refresh-dependencies`. If it still fails, delete the directory `.gradle` of the project.

The first build after you add the two files needs the network, because Gradle has to download the signatures.

## The plugin won't resolve at all

- `https://maven.framefork.org` has to be in `pluginManagement { repositories { … } }` in `settings.gradle.kts`, with its `content` filter; the [README](../README.md#usage) has the block. `mavenCentral()` alone finds only the versions up to 0.7.3.
- **`Plugin … was not found` can also mean that the server cannot be reached.** Gradle does not mention the network in this message. Open `https://maven.framefork.org` in a browser. Builds whose Gradle cache has the plugin already are not affected.
- The consumer must be on **Gradle 9.0+** (a Kotlin-DSL plugin built on Gradle 9 emits metadata only Gradle ≥ 8.11 can read; 9.0 is the supported floor).
- The `library-*` plugins are applied **without** a version — adding one errors, because they come in on the classpath via the settings plugin.
