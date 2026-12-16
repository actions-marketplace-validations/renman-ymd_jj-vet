---
title: "In a git repository, checks run in copies inside .git"
weight: 9
---

`jj run` checks revisions out into copies under `.jj/run/` of the jj repository it runs in, and has no option to put them elsewhere. In a jj repository, the copies are in the repository's own `.jj/`. In a git repository, the jj repository is jj-vet's own, at `.git/jj-vet/shadow`, so every check runs in a directory inside `.git`. There, git refuses to work and Nix does not read the copy as a flake. A tool with a rule about paths inside `.git`, such as Vite's file-serving deny list, applies it to every file of the copy. jj-vet keeps the shadow in `.git` all the same, so that a check runs inside the version-control directory of the repository it checks, whichever kind it is.

## Considered Options

- **A shadow outside the repository, in a cache directory keyed by the path of the git directory.** Rejected: a check would run in a different place in a git clone than in a jj repository, and a policy shared by people who use both could pass for one and fail for the other. The shadow would also outlive its repository, and a repository moved elsewhere would leave its old shadow behind.
- **A shadow outside the checkout in GitHub Actions only**, where the checkout is thrown away after the job. Rejected for the same reason: CI would run checks in a place no clone has.

## Consequences

- A copy is always below the working copy. A tool that searches parent directories for something the copy lacks, as Node does for `node_modules`, finds it in the working copy, untracked files included, and a check can pass on files the commit does not have. jj-vet does not sandbox checks: holding a check inside its copy would take a sandbox from each operating system jj-vet runs on natively (ADR 0001). A policy brings what its checks read into the copy with `[bootstrap]`. The flake export (ADR 0007) builds from a copy of the source in Nix's build directory, which has no working copy above it.
- A tool's rules about paths inside `.git` are the tool's to configure. A check that runs such a tool relaxes the rule for that check, as it would have to for `.jj/` if the tool knew jj.
- In a copy, git does not work in a git repository, and in a colocated one it reports on the working tree, uncommitted changes included. Nix refuses to read `.` as a flake in both. A check reaches its commit through `JJ_COMMIT_ID` and jj's git store, or runs in the working copy with `workspace = true`.
- The copies stay between runs, one per job slot, with whatever the checks built in them, inside `.git` as they stay inside `.jj/` in a jj repository. Anything that copies `.git` takes them along.
