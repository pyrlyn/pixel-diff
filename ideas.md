# Ideas

Not approved yet.

- Test the Linux x86_64 Kotlin binaries on x86_64 hardware (today: Rosetta in Colima).
- Run the Kotlin/Native Linux tests (`scripts/kotlin-linux-test.sh`) and the C example in CI.
  Kotlin JVM tests already run on `ubuntu-latest`.
- Publish the Kotlin library to Maven Central instead of GitHub Packages only.
- Kotlin targets for Windows (mingwX64 and a JNI library), iOS and Android.
- Skip classifying regions that `maxRegions` will drop, for comparisons with thousands of regions.
- Detect baseline name collisions after `SnapshotVerifier.sanitize` (two names mapping to one file).
