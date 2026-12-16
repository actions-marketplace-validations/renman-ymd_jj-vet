---
title: Write checks
weight: 6
---

Recipes for the checks most projects need. Each one is a fragment of
`jj-vet.toml`; the [policy reference](../reference/policy.md) has every key,
and the [examples](../reference/examples.md) show whole policies.

## Run a check only when certain files change

Name the files in `[filesets]`, and list the names in `paths`:

```toml
[filesets]
RUST = 'root-glob:"**/*.rs"'
MANIFESTS = 'root-glob:"**/Cargo.toml" | root-file:"Cargo.lock"'

[checks.clippy]
command = ["cargo", "clippy", "--all-targets", "--", "-D", "warnings"]
paths = ["RUST", "MANIFESTS"]
pass-files = false
```

The check is skipped when the commits being checked change no matching path.
Use `root-glob:` rather than `glob:`, which is relative to the directory jj runs
in. `pass-files = false` keeps the paths off the command line, for a tool that
works on the whole project.

## Give the changed files to a tool

With `paths` set and `pass-files` left at its default, the matching changed
paths are appended to a list command:

```toml
[checks.shellcheck]
command = ["shellcheck"]
paths = ["SHELL"]
```

To put them somewhere other than the end, write `"$files"` where they go:

```toml
command = ["prettier", "--check", "$files", "--log-level", "warn"]
```

In Nushell code they are the list `$files`. The list includes paths the
commits deleted, so skip those:

```toml
command = "^ruff check ...($files | where { path exists })"
```

## Check commit messages

A check with `input = "description"` receives the commit description on
standard input, or as `$in` in Nushell code, and runs once for every commit,
without checking anything out:

```toml
[checks.message]
command = ["bunx", "commitlint"]
input = "description"
stages = ["push", "ci"]
```

```toml
[checks.message]
command = '''
let subject = $in | lines | get 0? | default ""
if ($subject | str length) > 72 {
  error make --unspanned { msg: $"subject over 72 characters: ($subject)" }
}
'''
input = "description"
```

In a git repository, the `commit-msg` hook runs these checks too, as you
commit. In GitHub Actions they need the history; see
[Check every commit of a pull request](github-actions.md#check-every-commit-of-a-pull-request).

## Skip a check when a tool or service is missing

`requires` skips a check when a program is not on `PATH`:

```toml
[checks.typecheck]
command = ["bun", "run", "typecheck"]
requires = ["bun"]
```

For anything else, `skip-if` runs a command, and skips the check when it
exits with status 0. A Docker daemon that is installed but not running is a
common case:

```toml
[checks.integration]
command = ["bun", "test", "--integration"]
skip-if = 'if (do { ^docker info } | complete).exit_code == 0 { exit 1 }'
skip-reason = "no Docker daemon"
stages = ["ci"]
```

A skip is reported, and passes, except under `--strict`, where it fails. The
GitHub action runs strictly, so a check that can be skipped locally has to run
in CI.

## Install dependencies before the checks

Each revision is checked in a copy that holds tracked files only. Install what
the checks need with `[bootstrap]`:

```toml
[bootstrap]
command = ["bun", "install", "--frozen-lockfile"]
fingerprint = ["bun.lock", "package.json"]
```

It runs in a copy before that revision's checks, and again only when its
command, the toolchain or a `fingerprint` file changes. Copies are reused
between runs, so it is usually a one-off.

## Build once, then test the build

The checks of a revision run one after another, in the order the policy
declares them, in the same copy. A later check sees what an earlier one built:

```toml
[checks.build]
command = ["make"]

[checks.executables]
command = "for bin in [my_program] { if not ($bin | path exists) { error make --unspanned { msg: $'make did not produce ($bin)' } } }"
```

If `build` fails, `executables` still runs, and reports the missing file.

## Keep a check inside its copy

The copy a revision is checked in sits inside your repository: under
`.jj/run/` in a jj repository, under `.git/jj-vet/shadow/.jj/run/` in a git
one. [How a run works](../explanation/how-it-runs.md#the-copies-sit-inside-the-repository)
explains why. A check that looks outside its copy finds your working copy,
which is not the commit being checked.

Install what a check needs beyond the commit's own files with `[bootstrap]`. A
tool that searches parent directories looks in your working copy for whatever
the copy lacks: Node resolves a package missing from the copy's `node_modules`
from yours, and the check can pass on a dependency the commit does not declare.

Reach the commit through jj. It sets `JJ_COMMIT_ID` to the commit being
checked, and `jj git root` prints the git store that holds it, in every kind of
repository. This check builds the commit's flake from its tracked files:

```toml
[checks.build]
command = '''
^nix build --no-link $"git+file://(^jj --ignore-working-copy git root)?rev=($env.JJ_COMMIT_ID)&allRefs=1"
'''
requires = ["nix", "jj"]
```

`nix build .` works only in a jj repository without `.git`. In a git or
colocated repository, Nix finds the copy inside a git repository that does not
track it, and stops. A tool that needs a git repository runs in the working
copy, below.

In a git repository every file of the copy is inside `.git`, so a tool with a
rule about such paths applies it to all of them. Vite lists `**/.git/**` among
the default entries of `server.fs.deny`. Set the rule without that entry in the
configuration the check runs with.

## Run a check in the working copy

Tools that need a git repository, such as pre-commit, lefthook and hk, cannot
run in the copies jj-vet makes: in a git repository git refuses to work there,
and in a jj repository the copy is not a git working tree of its own. Give them
`workspace = true`, and they run in your working copy:

```toml
[checks.pre-commit]
command = ["pre-commit", "run", "--all-files"]
workspace = true
requires = ["pre-commit"]
cache = false
```

They then check your working copy, not the commit being published. Your
working copy is a git working tree in a git repository or a colocated jj one;
in a jj repository without `.git`, these tools do not work at all. Workspace
checks run before the others, and if one fails, the others do not start.

## Check each commit of a range on its own

By default a check runs once, on the newest commit of what is being checked,
and its `$files` are the paths changed anywhere in that range. With
`scope = "each"` it runs on every commit, with that commit's own changes:

```toml
[checks.build]
command = ["cargo", "build"]
scope = "each"
```

Use it when every commit must build on its own, for bisecting. It costs one
run per commit at the gate.

## Keep a check out of the gate

`stages` decides where a check runs. A slow check can run in CI only:

```toml
[checks.test]
command = ["cargo", "test"]
stages = ["ci"]
```

Run it locally when you want with `jj vet --stage ci`, or `jj-vet vet --stage ci`.

## Do not remember a check's result

A pass is remembered for the commit, and not run again. For a check whose
result depends on something outside the repository, such as a network
service, turn that off:

```toml
[checks.links-online]
command = ["lychee", "--no-progress", "docs"]
cache = false
```

`--no-cache` does the same for one run, for every check.

## Format code, and check the formatting

Declare the formatter for `jj fix` in `[format.<name>]`, and check that
nothing is left to format in a check:

```toml
[format.ruff]
command = ["ruff", "format", "--stdin-filename=$path", "-"]
patterns = ["PYTHON"]

[checks.format]
command = ["ruff", "format", "--check"]
paths = ["PYTHON"]
```

The gate never formats on its own. `jj vet --fix` or `jj push --fix` runs
`jj fix` first, which rewrites the commits it formats and their descendants.
`jj fix` on its own uses the same formatters.

## Move long Nushell code into a script

A check whose command is a `.nu` file runs under the same Nushell as jj-vet,
with no shebang or executable bit, and its `main` receives the paths:

```toml
[checks.links]
command = ["scripts/check-links.nu"]
paths = ["DOCS"]
```

```nushell
# scripts/check-links.nu
def main [...files: string] {
  for file in ($files | where { path exists }) {
    # …
  }
}
```
