---
title: CI
tags:
  - pixel-diff
  - guide
---

# CI

GitHub Actions runs the checks that used to live on CircleCI. Workflow YAML is generated from
CUE; do not edit the YAML by hand. The project site workflow is separate: see
[[#Website workflow]].

## How it works

The source of CI is [`ci/cue/`](../ci/cue/). It embeds
[`pipeline.#Project`](https://github.com/pyrlyn/ci) from [pyrlyn/ci](https://github.com/pyrlyn/ci)
at the commit in [`ci/cue/revision`](../ci/cue/revision). `bash ci/cue/gen.sh` writes
[`.github/workflows/ci.yml`](../.github/workflows/ci.yml) and
[`.github/workflows/ci-command.yml`](../.github/workflows/ci-command.yml). The `generated` job
fails when those files differ from the CUE.

Jobs, in order. `linux` and `macos` start together after `generated` and `lint`. A failed
`lint` or `generated` job cancels the rest of the run.

| Stage | Job | Runner | What it runs |
|-------|-----|--------|--------------|
| 1 | `generated` | `ubuntu-latest` | `bash ci/cue/gen.sh check` |
| 1 | `lint` | `ubuntu-latest` | `moon run core:fmt core:check-stamp` |
| 2 | `linux` | `ubuntu-latest` | `moon run core:lib core:test`, then `./gradlew jvmTest` |
| 2 | `macos` | `macos-latest` | every CI-enabled Moon task: format, stamp, lib, tests, XCFramework, release zip verify, `swift test`, CLI release build |
| — | `manual-result` | `ubuntu-latest` | copies a `workflow_dispatch` result onto the commit (GitHub does not count dispatched runs on a pull request) |

Toolchains (Zig, Moon, CUE) come from [`mise.toml`](../mise.toml) via `jdx/mise-action`. The
Kotlin JVM tests use Eclipse Temurin 21 through `actions/setup-java` (the JDK is not in
`mise.toml` because only that job needs it). Action pins and the `/ci` command live in pyrlyn/ci.

The former CircleCI pipeline maps as: `lint` → `lint`, `generated` → `generated`, `moon` →
`macos`. There was no CircleCI release or publish job; cutting a GitHub Release is still
manual, see [[releasing]].

`macos` always runs the CI-enabled Moon tasks, not `moon ci`. `moon ci` would skip Swift and
the XCFramework when a change only touches CI or docs, which hides whether the GitHub-hosted
macOS image can still build the package.

Moon still resolves the default branch (`main`) for VCS. Pull-request checkouts are detached,
so each Moon job fetches `origin/main` and creates a local `main` ref before it runs.

## How to enable and disable

CI starts by itself when:

- a pull request is **opened**, **reopened**, or marked **ready for review**;
- someone **pushes to `main`**;
- someone runs the **CI** workflow by hand (`workflow_dispatch`, or
  `gh workflow run ci.yml --ref <branch>`).

It does **not** start on later pushes to an open pull request, and it does **not** start for
**draft** pull requests. To run it for the last commit of a pull request, comment `/ci`,
`run ci`, or `запусти ci` on a line of its own. That needs write access. GitHub starts the
comment workflow from the default branch, so the comment works only after `ci-command.yml` is
on `main`. A branch opened before that needs `main` merged into it first.

A pull request from a fork cannot use `/ci`: a dispatched run could read secrets. Close and
reopen the pull request instead, which runs CI with the `pull_request` event.

To skip CI on a change, keep the pull request as a draft. To stop an in-progress run, cancel
it in the Actions UI; a new run of the same pull request cancels the previous one
(`cancel-in-progress`). Pushes to `main` do not cancel each other (the concurrency group is
the commit SHA).

[`.github/workflows/website.yml`](../.github/workflows/website.yml) is independent. Path
filters limit it to `website/`, `docs/`, `README.md`, and itself.

## How to test

```sh
bash ci/cue/gen.sh          # write .github/workflows/ci.yml and ci-command.yml
bash ci/cue/gen.sh check    # fail when they differ from the CUE; writes nothing
bash ci/cue/gen.sh update   # take the newest pyrlyn/ci main, then rewrite them
mise exec -- moon run core:fmt core:check-stamp core:lib core:test
(cd kotlin && ./gradlew jvmTest)   # needs JDK 21
```

The `generated` job is the drift check. After editing `ci/cue/*.cue`, run `bash ci/cue/gen.sh`
and commit the YAML it writes. Never edit the generated files.

On a pull request, `/ci` starts the same workflow GitHub would have started at open. The
`manual-result` job then writes commit statuses so the pull request sees the run.

## Limitations

- **Swift, the XCFramework and `core:release-verify` run only on `macos-latest`.** GitHub-hosted
  macOS images are Apple silicon (`macos-latest` currently aliases the same arm64 pool as
  `macos-15` / `macos-26`). Intel macOS is not a test host ([[platforms]]). The job waits up
  to 180 minutes including queue time; GitHub macOS runners can sit in queue for a long time
  at peak demand (the first `macos-26` attempt here was cancelled after an hour still queued).
- **Xcode is whatever `macos-latest` ships**, not the CircleCI pin `27.1.0`. The job prints
  `xcodebuild -version`.
- **Kotlin/Native Linux tests and `scripts/kotlin-linux-test.sh` are not in CI.** They need
  Colima or another Docker host. `macosArm64Test` is not in CI either; run it locally on a
  Mac. The C example (`examples/c`) is not in CI. Those remain local checks; see
  [ideas.md](../ideas.md).
- **No artifacts are uploaded.** Failure logs are the job output. Diff images from a failed
  Swift snapshot stay on the runner and are discarded.
- **No CircleCI project is required.** After this workflow is on `main`, disconnect the
  CircleCI project and drop CircleCI from required checks; require the GitHub Actions jobs
  instead (`generated`, `lint`, `linux`, `macos`). Dispatched runs report as
  `run ci / ci.yml` via `manual-result`.
- **`/ci` on a branch that does not contain `ci.yml` fails** until `main` (which has the
  workflow) is merged into that branch.
- **Secrets.** The CI workflow uses only `GITHUB_TOKEN`. The website workflow needs
  `CLOUDFLARE_API_TOKEN` and `CLOUDFLARE_ACCOUNT_ID` for pull-request previews; those are
  organization secrets and are unchanged. Releasing still uses a human `gh release create`
  ([[releasing]]); there is no publish job to give extra secrets.
- **pyrlyn/ci is pinned** in `ci/cue/revision`. Bump it with `bash ci/cue/gen.sh update` and
  review the generated YAML. Do not use `pyrlyn/private-ci`.
