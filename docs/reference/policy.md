---
title: Policy file
weight: 1
---

Every key `jj-vet.toml` accepts, with its type, its default and what jj-vet
checks about it. For how to write a policy, start with the
[tutorial](../tutorials/first-gate.md); for why the file is shaped this way,
see [how a run works](../explanation/how-it-runs.md).

## Location

The policy is `jj-vet.toml` at the root of the repository, and nowhere else.
One run reads it once, from the working copy, and applies it to every revision
in scope: a commit is never checked against the policy it carried itself.

A file that is not valid TOML is refused, and the error shows the line the
parser stopped at, with its reason. A key jj-vet does not know is refused too,
at every level: the error shows its line and lists the keys that level
accepts. Most values are not type-checked beyond what the
tables below say, so a string where a list belongs is not always caught.

`jj-vet policy` prints the policy as jj-vet reads it, with every default
applied; `jj-vet policy <file> --json` reads a file on its own, with no
repository around it.

## Top level

| Table | Required | Holds |
| --- | --- | --- |
| `[jj-vet]` | no | settings for jj-vet itself |
| `[filesets]` | no | named filesets |
| `[bootstrap]` | no | one command run in each isolated copy before its checks |
| `[format.<name>]` | no | formatters for `jj fix` |
| `[checks.<name>]` | no | the checks |

## `[jj-vet]`

| Key | Type | Default | Meaning |
| --- | --- | --- | --- |
| `version` | integer | `1` | The policy format. A value above 1 prints a warning and is read as version 1. |
| `toolchain` | string | none | A flake reference to a devShell. Where Nix is installed, every check, `skip-if`, `requires` lookup and the bootstrap run in it. A reference starting with `.` is resolved from the repository root and, in a jj repository without `.git`, read from jj's git store at the working copy's commit. Must be a non-empty string. |

```toml
[jj-vet]
version = 1
toolchain = "./nix#ci"
```

## `[filesets]`

A table of names to [jj filesets](https://docs.jj-vcs.dev/latest/filesets/).
jj-vet renders each one into jj's repository configuration as a
`fileset-aliases` entry, so the same name works in `paths`, in `patterns`, and
in any jj command you type. jj-vet does not validate them; jj reports a bad
fileset the first time it is used.

```toml
[filesets]
SRC = 'root-glob:"src/**/*.ts" ~ root-glob:"**/node_modules/**"'
TESTS = 'root-glob:"tests/**"'
ALL_TS = 'SRC | TESTS'
```

Use `root-glob:` and `root-file:`. A plain `glob:` is resolved against the
directory jj runs in, which differs between a terminal in a subdirectory and
the gate.

## `[bootstrap]`

One command run inside an isolated copy before any of that revision's checks,
and run again only when something it depends on changes. It never runs for
`workspace = true` checks, under `--here`, in the `commit-msg` hook, or in the
flake export.

| Key | Type | Default | Meaning |
| --- | --- | --- | --- |
| `command` | string or list | required | A [command](#commands). It must not be empty. |
| `fingerprint` | list of paths | `[]` | Files whose contents decide when the bootstrap runs again. Plain paths from the repository root, not filesets or globs. A missing file counts as a value of its own. |

The bootstrap runs again in a copy when the command, the toolchain, or the
contents of a fingerprint file change. Each copy keeps its own record, which jj
deletes whenever it empties the copy, after an interrupted run for example. A
new or emptied copy runs the bootstrap once.

```toml
[bootstrap]
command = ["bun", "install", "--frozen-lockfile"]
fingerprint = ["bun.lock", "package.json"]
```

## `[format.<name>]`

jj's own [`fix.tools`](https://docs.jj-vcs.dev/latest/config/#code-formatting-and-other-file-content-transformations)
schema. jj-vet renders each table into jj's repository configuration, so
`jj fix`, `jj vet --fix` and `jj push --fix` use it.

| Key | Type | Default | Meaning |
| --- | --- | --- | --- |
| `command` | list of strings | required | The formatter. It reads the file on stdin and writes the result to stdout. `$path` is replaced by the file's path. A string is refused here. |
| `patterns` | list of filesets | required | Which files it formats. Must not be empty. |
| `enabled` | boolean | `true` | |
| `line-range-arg` | string | none | Passed through to jj. |
| `run-tool-if-zero-line-ranges` | boolean | none | Passed through to jj. |

jj-vet writes these into a block between markers in the file
`jj config path --repo` names, and refreshes the block whenever `jj-vet.toml`
changes. It refuses to render when that file already declares `[fix.tools]` or
`[fileset-aliases]` tables of its own outside the block.

```toml
[format.prettier]
command = ["bunx", "prettier", "--stdin-filepath=$path"]
patterns = ["SRC"]
```

## `[checks.<name>]`

The name is any TOML key. Checks run in the order the file declares them.

| Key | Type | Default | Meaning |
| --- | --- | --- | --- |
| `command` | string or list | required | What to run. See [Commands](#commands). |
| `stages` | list of strings | `["push"]` | The stages this check belongs to. `push` is the gate; any other name is yours to choose. |
| `scope` | `"tip"` or `"each"` | `"tip"`, or `"each"` when `input = "description"` | `tip`: run once, on the newest commit of each line being checked. `each`: run on every commit in scope. |
| `input` | `"files"` or `"description"` | `"files"` | `description`: the commit description arrives on stdin, and no files are passed. |
| `paths` | list of filesets | `[]` | Skip the check when nothing in scope changed a matching path. Ignored for description checks. |
| `pass-files` | boolean | `true` | Give the matching changed paths to the command. With `false`, `paths` only decides whether the check runs. |
| `requires` | list of program names | `[]` | Skip the check when one of these is not on `PATH`. |
| `skip-if` | string or list | none | A command; exit status 0 means skip. An empty string or list means none. |
| `skip-reason` | string | `"skip-if matched"` | What the skip line says. |
| `workspace` | boolean | `false`, or `true` when `input = "description"` | Run in the real working copy instead of an isolated copy. |
| `cache` | boolean | `true` | Remember that this commit passed this check. |
| `enabled` | boolean | `true` | `false` removes the check from every stage. |
| `doc` | string | `""` | A note, shown by `jj-vet checks` and in the plan action's matrix. |

There is no per-check `toolchain`, working directory, environment, timeout or
operating-system key.

### Which paths a check sees

`paths` is matched against the paths changed in scope, not against every file
in the tree:

- with `scope = "each"`, the paths the commit itself changed;
- with `scope = "tip"`, the paths changed anywhere in the range being checked,
  so a check on the tip of a three-commit stack sees the changes of all three.

A merge counts only what it changes itself, not what it merges in: a branch
that merged its base in is seen with its own changes, not the base's.

Deleted paths are included, so a command handed `$files` should not assume
each one exists. A rename lists only the new path. With no `paths`, nothing is
passed and the check always runs.

A check skipped because nothing matched is not a failure, even under
`--strict`: the check had nothing to do. A check skipped by `requires` or
`skip-if` is a failure under `--strict`, since it could not run.

## Commands

A check's `command`, its `skip-if`, and the bootstrap's `command` each take one
of two forms.

A string is Nushell code. It runs under the `nu` that runs jj-vet, with no
Nushell configuration loaded, as the body of a `main` function whose rest
parameter is `$files`. A description check reads the description from `$in`.
The check fails when the code raises an error, calls `exit` with a non-zero
status, or runs an external command that fails. Line numbers in a Nushell error
are one higher than in the policy, because of the function wrapped around the
code.

```toml
[checks.todo]
command = "rg --fixed-strings TODO ...$files"
paths = ["SRC"]
```

A list is a program and its arguments. The matching changed paths are
appended, or put where an element that is exactly `"$files"` stands; with
`pass-files = false` they are left out and a `"$files"` element is removed. A
list whose program ends in `.nu` is run by jj-vet's own `nu`, so it needs no
shebang and no executable bit, and its `def main [...files]` receives the
paths.

```toml
[checks.links]
command = ["scripts/check-links.nu"]
```

Nushell gives no stability guarantee between minor versions, so Nushell code
in a policy can break when the `nu` running jj-vet is upgraded. A check written
in Nushell forgets its cached passes when the Nushell version changes.

## What a check runs with

| | Isolated copy (default) | `workspace = true`, `--here`, `commit-msg` |
| --- | --- | --- |
| Working directory | the root of the copy `jj run` made | the repository root |
| `JJ_COMMIT_ID`, `JJ_CHANGE_ID`, `JJ_WORKSPACE_ROOT` | set by `jj run` | not set |
| Untracked files (`node_modules`, `target/`) | absent, unless the bootstrap or an earlier check made them | whatever your working copy has |
| devShell environment | when `toolchain` is set and Nix works | the same |

Every isolated check of one revision runs in the same copy, one after another,
so a later check sees files an earlier one wrote. A failing check does not stop
the others of that revision; it stops the run before the next revision.

jj-vet sets no variable naming the stage, the revset or the check.

## The cache

A pass is remembered per check and per commit, under the check's identity: a
hash of everything that could change its verdict. That is the command, `scope`,
`input`, `workspace`, `paths`, `pass-files`, the filesets those paths name, the
bootstrap (for an isolated check), jj-vet's version, Nushell's version for a
check written in Nushell, and the devShell's environment when a toolchain is
in use. `stages`, `enabled`, `requires`, `skip-if`, `skip-reason`, `doc` and
`cache` are not part of it, so editing them forgets nothing.

Only passes are stored, and only with `cache = true`. Every run removes the
entries of checks that no longer exist and of identities that no longer match.
What the cache cannot see is a tool on `PATH` that was upgraded, or a lockfile
outside the bootstrap's `fingerprint`; `--no-cache` and `cache = false` are for
those. The entries live in `.jj/jj-vet/cache/`, or in `.git/jj-vet/shadow/.jj/`
in a git repository.
