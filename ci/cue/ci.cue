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
	macos: "macos-26" // Apple silicon; Intel macOS is not a test host (docs/platforms.md)
}

_setUp: [
	shared.#Checkout & {with: "persist-credentials": false},
	shared.#MiseInstall,
]

// Order: linters and the generated-file check, then Linux tests, then macOS. A failed job
// stops the rest. A pull request starts CI once, when it is opened or marked ready for
// review. Drafts and later pushes start nothing: comment `/ci` or `run ci` on the pull
// request to run it for the last commit (ci-command.cue).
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
			name:              "macos"
			needs:             ["linux"]
			"runs-on":         _runners.macos
			"timeout-minutes": 60
			steps: [
				for s in _setUp {s},
				{
					name: "Xcode version"
					run:  "xcodebuild -version"
				},
				// moon compares against the default branch when deciding what is affected;
				// the tasks below always run, so this is only a fallback for Moon's VCS.
				{
					name: "Fetch main"
					run:  "git fetch origin main:refs/remotes/origin/main || true"
				},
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
