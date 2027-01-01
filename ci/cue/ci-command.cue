package ci

import "github.com/pyrlyn/ci/pipeline"

// Starts CI for the last commit of a pull request when someone with write access
// comments `/ci`, `run ci` or `запусти ci` on a line of its own.
workflows: "ci-command": pipeline.#CommandWorkflow
