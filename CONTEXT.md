# jj-vet

Checks declared once, in a versioned file, and run over the revisions a repository is about to publish: at the push gate, on demand, and in CI, for jj and plain git repositories alike.

## Language

**Policy**:
The versioned file at the repository root that declares a repository's checks, stages, filesets, formatters and bootstrap. It travels with the code and is reviewed with it.
_Avoid_: config, configuration, the CI file

**Config**:
Machine-local settings that are not versioned with the repository, such as the block jj-vet renders into jj's per-repository config.
_Avoid_: policy, settings

**Check**:
One named command in the policy, with the rules for which revisions it applies to and when it is skipped.
_Avoid_: job, task, hook

**Stage**:
A named set of checks run together; `push` is the one the gate runs.
_Avoid_: phase, step

**Gate**:
The point where work is published (`jj push`, or git's `pre-push` hook), at which the `push` stage must pass.
_Avoid_: pre-commit, hook

**Verdict**:
The outcome of one check on one revision: pass, fail or skip, always with how it was reached.
_Avoid_: result, status

**Isolated copy**:
A private checkout of one revision, made by `jj run`, in which a check runs without touching the working copy.
_Avoid_: worktree, sandbox

**Bootstrap**:
The one command run inside an isolated copy before any check, repeated only when what it depends on changes or the copy has been emptied.
_Avoid_: setup, install step

**Toolchain**:
Where a check's programs come from: the machine's PATH, or a devShell of the repository's flake when Nix is present.
_Avoid_: environment, dependencies, requirements

**Flake export**:
The checks of one stage, turned into flake checks that `nix flake check` builds.
_Avoid_: Nix checks, flake integration
