---
title: "A relative toolchain is read from jj's git store when there is no .git"
weight: 8
---

In a jj repository without `.git`, Nix reads a relative flake reference as a `path:` flake and copies the whole directory into its store, `.jj/`, untracked files and any workspaces kept inside it included, each time the flake changes. ADR 0006 answered that with a warning and the advice to keep the devShell in a flake of its own, at the cost of a second lock file pinning the same inputs as the root flake. jj-vet instead hands Nix a `git+file` reference to jj's own git store, the one `jj git root` prints, at the working copy's commit, with `dir=` for a flake in a subdirectory. Nix then copies only that commit's tracked files, and the policy's reference stays as it was written.

## Considered Options

- **The commit of each revision checked.** Rejected: the toolchain is resolved once per run (ADR 0006), and a stack of commits would cost one evaluation per commit. The working copy's commit holds the files the path flake read.
- **Reading the devShell again for every new commit.** Rejected: the working copy's commit changes with nearly every edit.
- **Reading it again only when `flake.nix` or `flake.lock` changes**, as for a path flake. Rejected for this reference: a devShell defined in a file the flake imports, such as `nix/shells.nix`, would keep its old environment.

## Consequences

- The environment is read again when the tracked tree of the flake's directory changes: any tracked file for a flake at the root, only those under `nix/` for `./nix#ci`. The tree comes from `git rev-parse <commit>:<dir>` on jj's store; where no `git` program runs, the commit stands in for it. jj itself runs `git` for `jj git fetch` and `jj git push`.
- The reference carries `allRefs=1`: Lix 2.95 looks for the commit only under the store's `HEAD` without it, and the working copy's commit is reachable only from jj's own refs. Nix 2.36 finds it either way.
- Only the files jj tracks reach Nix, so a flake that needs an ignored file cannot be evaluated from the store, and the checks fall back to `PATH`, saying why (ADR 0006).
- Where the reference cannot be built, for a flake outside the repository, a reference with a query, or a repository jj gives no git store for, Nix is handed the absolute path as before, with ADR 0006's warning.
- A colocated repository and a git repository are unchanged: Nix already reads their work tree through git.
