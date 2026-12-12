package org.framefork.build

import org.gradle.testkit.runner.GradleRunner
import java.io.File

/**
 * Entry point every functional test uses to build its [GradleRunner], in place of [GradleRunner.create].
 *
 * When the `framefork.testedGradleVersion` system property is non-empty (surfaced by the `functionalTest` task from
 * `-PtestedGradleVersion`), the runner is pinned to that Gradle version via [GradleRunner.withGradleVersion], so the
 * whole functional suite can be replayed against the consumer baseline (`-PtestedGradleVersion=9.0`). When the property
 * is unset the runner uses TestKit's embedded/current Gradle, preserving each test's default behavior.
 *
 * Every runner uses the TestKit Gradle home from the `framefork.testKitDir` system property, a fixed directory the `functionalTest` task
 * sets, so the consumer builds reuse the dependencies earlier runs downloaded and CI can cache them. TestKit's default home is in the
 * system temp directory, which CI does not keep. The test forks may share the directory: Gradle locks its caches.
 *
 * Callers keep chaining `withProjectDir` / `withPluginClasspath` / `withArguments` themselves — this factory only owns
 * the version selection, so tests that deliberately skip `withPluginClasspath()` (marker-resolution) stay unaffected.
 */
internal fun frameforkRunner(): GradleRunner {
    val testKitDir = requireNotNull(System.getProperty("framefork.testKitDir")) { "framefork.testKitDir must be set by the functionalTest task" }
    val runner = GradleRunner.create().withTestKitDir(File(testKitDir))
    val testedGradleVersion = System.getProperty("framefork.testedGradleVersion").orEmpty()
    if (testedGradleVersion.isNotEmpty()) {
        runner.withGradleVersion(testedGradleVersion)
    }
    return runner
}
