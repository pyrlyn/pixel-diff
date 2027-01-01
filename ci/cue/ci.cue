// CI for pixel-diff. .github/workflows/ci.yml and ci-command.yml are generated from this
// package with `bash ci/cue/gen.sh`. Never edit those YAML files by hand.
//
// .github/workflows/website.yml is not generated here; it is a hand-written caller of the
// reusable website workflow in pyrlyn/ci.
package ci

import (
	"github.com/pyrlyn/ci/pipeline"
	shared "github.com/pyrlyn/ci/steps"
)

_runners: {
	linux: "ubuntu-latest"
	macos: "macos-latest" // Apple silicon (same pool as macos-15 / macos-26); Intel macOS is not a test host
}

_setUp: [
	shared.#Checkout & {with: {
		"persist-credentials": false
		"fetch-depth":         0
	}},
	shared.#MiseInstall,
]

// Moon's default branch is `main` (.moon/workspace.yml). A GitHub pull_request checkout
// is detached at the merge commit and has no `main` ref, so `moon run` fails with
// `fatal: ambiguous argument 'main'`. CircleCI fetched this too.
_fetchMain: {
	name: "Fetch main"
	run: """
		set -eu
		git fetch --no-tags origin main:refs/remotes/origin/main
		git rev-parse --verify main >/dev/null 2>&1 || git branch main origin/main
		"""
}

// Order: linters and the generated-file check, then Linux and macOS in parallel. A failed
// generated or lint job stops the rest. A pull request starts CI once, when it is opened
// or marked ready for review. Drafts and later pushes start nothing: comment `/ci` or
// `run ci` on the pull request to run it for the last commit (ci-command.cue).
//
// Mapping from the former CircleCI jobs:
//   lint      -> lint
//   generated -> generated
//   moon      -> macos (every CI-enabled Moon task, always, not only affected files)
workflows: ci: {
	name: "CI"
	on: {
		push: branches:      ["main"]
		pull_request: types: pipeline.#PullRequestTypes
		workflow_dispatch: {}
	}
	permissions: contents: "read"
	concurrency: pipeline.#Concurrency & {
		#push:                "sha"
		"cancel-in-progress": "${{ github.event_name != 'push' }}"
	}

	jobs: {
		generated: pipeline.#Generated & {
			name:      "generated"
			#stopRun:  true
			"runs-on": _runners.linux
		}
		lint: {
			name:              "lint"
			if:                pipeline.#NotDraft
			"runs-on":         _runners.linux
			"timeout-minutes": 10
			permissions:       pipeline.#StopPermissions
			steps: [
				for s in _setUp {s},
				_fetchMain,
				{
					name: "Check the Zig format and the release stamp"
					run:  "mise exec -- moon run core:fmt core:check-stamp"
				},
				pipeline.#StopRun,
			]
		}
		linux: {
			name:              "linux"
			needs:             ["generated", "lint"]
			"runs-on":         _runners.linux
			"timeout-minutes": 30
			steps: [
				for s in _setUp {s},
				_fetchMain,
				{
					name: "Zig library and tests"
					run:  "mise exec -- moon run core:lib core:test"
				},
				{
					uses: shared.#Actions.setupJava.ref
					with: {
						distribution:   "temurin"
						"java-version": "21"
					}
				},
				{
					uses: shared.#Actions.setupGradle.ref
				},
				{
					name: "Kotlin JVM tests"
					run:  "cd kotlin && ./gradlew --no-daemon jvmTest"
				},
			]
		}
		macos: {
			name: "macos"
			needs: ["generated", "lint"]
			"runs-on":         _runners.macos
			"timeout-minutes": 180
			steps: [
				for s in _setUp {s},
				{
					name: "Xcode version"
					run:  "xcodebuild -version"
				},
				_fetchMain,
				{
					name: "CI-enabled Moon tasks"
					run:  "mise exec -- moon run core:fmt core:check-stamp core:lib core:test core:build core:release-verify swift:test swift:cli"
				},
			]
		}
		"manual-result": pipeline.#ManualResult & {
			needs: ["generated", "lint", "linux", "macos"]
		}
	}
}
