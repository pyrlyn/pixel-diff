// SPDX-License-Identifier: Apache-2.0
//
// CI for pixel-diff. Edit this file, then run ci/generate.sh; the YAML is generated.
//
// One pipeline definition drives the generated CircleCI config (.circleci/config.yml).
// There are no GitHub Actions workflows in this repository.
package ci

import "strings"

// The pipeline. `lint` checks the Zig format and the release stamp and `generated` is the drift check
// for the generated files, both on Linux. `moon` builds and tests the Zig core and the Swift package
// on macOS and starts only after both passed.
pipeline: jobs: {
	lint: command:      "mise exec -- moon run core:fmt core:check-stamp"
	moon: command:      "mise exec -- moon ci"
	generated: command: "ci/check.sh"
}

// Newest generally available Xcode image on CircleCI. Its Swift toolchain satisfies
// swift-tools-version 6.0 and the macOS 14 deployment target in Package.swift.
_xcode: "27.1.0"

// Must match the cue version pinned in mise.toml.
_cueVersion:          "0.18.0"
_cueLinuxAMD64SHA256: "6f763cc20c42174344fbead70737714d63a50c3fa7ec71179e67974c4f9c5f81"

// mise installs the tools pinned in mise.toml (zig, moon, cue). mise itself is pinned here and
// verified by SHA-256 before it runs.
_miseVersion:          "v2026.12.1"
_miseLinuxX64SHA256:   "30df70ba1573f1a904d34ca07f2004a48f7ceb134b4d4fc2b716d33bca6ccaa6"
_miseMacOSARM64SHA256: "6e4146328883ab8de77476e7944ee8003e623b3eaede36912ade3f2869ee1e58"

// Read by ci/generate.sh: the generated files and the expressions that render them.
outputs: [
	{path: ".circleci/config.yml", expr: "circleci"},
]

// One "<path> <expression>" line per output.
manifest: strings.Join([for o in outputs {"\(o.path) \(o.expr)"}], "\n")

circleci: {
	version: "2.1"
	jobs: {
		lint: {
			docker:         [{image: "cimg/base:stable"}]
			resource_class: "small"
			steps: [
				"checkout",
				{
					run: {
						name: "Install mise \(_miseVersion)"
						command: """
							set -eu
							tmp=$(mktemp -d)
							trap 'rm -rf "$tmp"' EXIT
							curl -fsSL https://github.com/jdx/mise/releases/download/\(_miseVersion)/mise-\(_miseVersion)-linux-x64.tar.gz -o "$tmp/mise.tar.gz"
							printf "%s  %s\\n" "\(_miseLinuxX64SHA256)" "$tmp/mise.tar.gz" | sha256sum -c -
							mkdir -p "$HOME/.local"
							tar -xz -C "$HOME/.local" -f "$tmp/mise.tar.gz" --strip-components=1 mise/bin/mise
							echo 'export PATH="$HOME/.local/bin:$PATH"' >> "$BASH_ENV"
							"$HOME/.local/bin/mise" --version
							"""
					}
				},
				{
					run: {
						name: "Install pinned tools (zig, moon)"
						command: """
							set -eu
							mise trust
							mise install zig aqua:moonrepo/moon
							"""
					}
				},
				{run: {name: "Check the Zig format and the release stamp", command: pipeline.jobs.lint.command}},
			]
		}
		moon: {
			macos: xcode: _xcode
			// The only macOS resource class on the CircleCI Free plan.
			resource_class: "m4pro.medium"
			steps: [
				"checkout",
				{
					run: {
						name: "Install mise \(_miseVersion)"
						command: """
							set -eu
							tmp=$(mktemp -d)
							trap 'rm -rf "$tmp"' EXIT
							curl -fsSL https://github.com/jdx/mise/releases/download/\(_miseVersion)/mise-\(_miseVersion)-macos-arm64.tar.gz -o "$tmp/mise.tar.gz"
							printf "%s  %s\\n" "\(_miseMacOSARM64SHA256)" "$tmp/mise.tar.gz" | shasum -a 256 -c -
							mkdir -p "$HOME/.local"
							tar -xz -C "$HOME/.local" -f "$tmp/mise.tar.gz" --strip-components=1 mise/bin/mise
							echo 'export PATH="$HOME/.local/bin:$PATH"' >> "$BASH_ENV"
							"$HOME/.local/bin/mise" --version
							"""
					}
				},
				{
					run: {
						name: "Install pinned tools (zig, moon, cue)"
						command: """
							set -eu
							mise trust
							mise install
							"""
					}
				},
				// moon compares against the default branch to decide what is affected.
				{run: {name: "Fetch main", command: "git fetch origin main:refs/remotes/origin/main || true"}},
				{run: {name: "Run moon ci", command: pipeline.jobs.moon.command}},
			]
		}
		generated: {
			docker:         [{image: "cimg/base:stable"}]
			resource_class: "small"
			steps: [
				"checkout",
				{
					run: {
						name: "Install cue \(_cueVersion)"
						command: """
							set -eu
							tmp=$(mktemp -d)
							trap 'rm -rf "$tmp"' EXIT
							curl -fsSL https://github.com/cue-lang/cue/releases/download/v\(_cueVersion)/cue_v\(_cueVersion)_linux_amd64.tar.gz -o "$tmp/cue.tar.gz"
							printf "%s  %s\\n" "\(_cueLinuxAMD64SHA256)" "$tmp/cue.tar.gz" | sha256sum -c -
							sudo tar -xz -C /usr/local/bin -f "$tmp/cue.tar.gz" cue
							cue version
							"""
					}
				},
				{run: {name: "Check generated CI files", command: pipeline.jobs.generated.command}},
			]
		}
	}
	// The linters first, then macOS: a failed linter leaves `moon` unstarted. When a pipeline starts,
	// and whether a new one cancels the old one, is set in the CircleCI project settings.
	workflows: pipeline: jobs: ["lint", "generated", {moon: requires: ["lint", "generated"]}]
}
