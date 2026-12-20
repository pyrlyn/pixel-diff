// SPDX-License-Identifier: Apache-2.0
package dev.pyrlyn.pixeldiff

import dev.pyrlyn.pixeldiff.internal.Core

/** Which diff artifacts to write. [Png] is the default. Same values as `pd_output_format`. */
public enum class DiffOutputFormat(internal val raw: Int, public val wireName: String) {
    /** Expected | Actual | Diff composite image (default). */
    Png(0, "png"),

    /** Self-contained interactive HTML viewer with zoom. */
    Html(1, "html"),

    /** Both files. */
    Both(2, "both"),
    ;

    public val includesPng: Boolean get() = this != Html
    public val includesHtml: Boolean get() = this != Png

    public companion object {
        /** The default format. */
        public val Default: DiffOutputFormat = Png

        /** Environment variable that selects the format when no parameter or flag is given. */
        public const val ENVIRONMENT_KEY: String = "PIXELDIFF_FORMAT"

        /** Parses `png`, `html` or `both` with the core parser (ASCII case-insensitive, spaces trimmed). */
        public fun parse(text: String): DiffOutputFormat? {
            if ('\u0000' in text) return null
            val raw = Core.parseOutputFormat(text) ?: return null
            return entries.firstOrNull { it.raw == raw }
        }

        /**
         * Resolves the effective format: [parameter] > [cliValue] > [environment] > [Default].
         * Unknown CLI or environment values throw instead of being ignored; a blank environment
         * value counts as unset. The same priority as the Swift `DiffOutputFormat.resolve`.
         *
         * @throws UnknownOutputFormatException for an unknown [cliValue] or environment value.
         */
        public fun resolve(
            parameter: DiffOutputFormat? = null,
            cliValue: String? = null,
            environment: Map<String, String> = emptyMap(),
        ): DiffOutputFormat {
            parameter?.let { return it }
            cliValue?.let { return parse(it) ?: throw UnknownOutputFormatException(it, "--format") }
            val env = environment[ENVIRONMENT_KEY]
            if (env != null && env.isNotBlank()) {
                return parse(env) ?: throw UnknownOutputFormatException(env, ENVIRONMENT_KEY)
            }
            return Default
        }
    }
}
