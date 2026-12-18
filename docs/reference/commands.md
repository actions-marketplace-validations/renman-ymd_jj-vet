---
title: Commands
weight: 2
---

Every jj-vet command, its flags and their defaults. jj-vet runs in three forms,
which take the same commands:

- as a script: `nu path/to/jj-vet/mod.nu vet`, which is what the jj aliases,
  the git hooks and the GitHub action run;
- through the `bin/jj-vet` symlink, or the `jj-vet` executable of the Nix
  package: `jj-vet vet`;
- as a Nushell module, after `use path/to/jj-vet`. The commands are then named
  after the directory's basename, so a checkout in a directory called `jj-vet`
  gives `jj-vet vet`, with Nushell's own help and completion.

In a jj repository, `jj vet` and `jj push` are the two jj aliases that
`jj-vet install` sets up, and they take the flags of `jj-vet vet` and
`jj-vet push`.

Run as a script, `--help` lists a command's flags without descriptions. The
descriptions are shown when jj-vet is loaded as a Nushell module, and on this
page.

## Exit status

| Status | Meaning |
| --- | --- |
| 0 | every selected check passed or was skipped |
| 1 | a check failed, or jj-vet refused or failed to run |

Loaded as a Nushell module, jj-vet raises an error starting with `jj-vet:`
instead of returning a status.

## Output

One line per verdict, then a summary:

```text
  —         itest            ‒  no Docker daemon
  qvzowpvq  lint-docs        ‒  no file matched DOCS
  qvzowpvq  fmt              ✓  cached
  qvzowpvq  typecheck        ✓  4.1s
ok — 2 passed, 2 skipped
```

The columns are the change id (or `—` for a check skipped before any revision
was looked at), the check name, the verdict (`✓` pass, `✗` fail, `‒` skip),
and the time taken or the reason. Lines come in this order: checks skipped by
`requires` or `skip-if`, checks skipped by `paths`, cached passes, then checks
that ran. A failing check's output is printed after its line; `--verbose`
streams every check's output as it runs.

## `jj-vet`

```text
jj-vet [--version]
```

Alone, it prints an overview of the commands. With `--version`, it prints its
name and the release in `lib/version.nu`, for example `jj-vet 2.3.0`. A Nix
build prints the release alone, without the date its package version adds.

## `jj-vet vet`

Run a stage over a set of revisions. Spelled `jj vet` in a jj repository with
the aliases installed.

| Flag | Default | Meaning |
| --- | --- | --- |
| `--stage`, `-s` | `push` | The stage to run. |
| `--revisions`, `-r` | see below | The revset to check. |
| `--here` | | Check the working copy as it is, with no checkout and no bootstrap. `-r` is ignored. |
| `--fix` | | Run `jj fix` over the revisions first. Refused in a git repository. |
| `--only` | all | Comma-separated check names. An unknown name selects nothing. |
| `--no-cache` | | Ignore remembered passes. New passes are still recorded. |
| `--jobs`, `-j` | `1` | Revisions checked in parallel. Above 1, check output is collected and shown at the end. |
| `--verbose` | | Stream each check's output. |
| `--strict` | | Fail on a check skipped by `requires` or `skip-if`, on a stage that selects no checks, and on a revset that names no revisions. |
| `--vcs` | detected | `jj` or `git`. |

Without `-r`, the revisions are your unpushed work:

| Repository | Default revset |
| --- | --- |
| jj | `reachable(@, mutable()) ~ (@ & empty() & description(exact:""))` |
| git | `(remote_bookmarks()..HEAD) ~ root()` |

The jj default leaves out `@` while it is empty and has no description, which
is how `jj new` and a push leave it. Once `@` changes a file or gets a
description, it is checked like any other commit.

Under `--here`, `paths` is matched against what `@` changes (in jj) or against
what the working tree changes relative to `HEAD`, untracked files included (in
git).

Revisions are checked oldest first. All checks of a revision run, and the run
stops at the first revision with a failure.

## `jj-vet push`

Run a stage over exactly what `jj git push` would publish, then publish it.
Spelled `jj push` with the aliases installed. Only for jj repositories: in a
git repository the `pre-push` hook is the gate.

```text
jj push [jj-vet flags] [jj git push arguments]
```

Arguments jj-vet does not recognise go to `jj git push` unchanged.

| Flag | Meaning |
| --- | --- |
| `--no-verify` | Publish without running any check. |
| `--no-tug` | Do not move the nearest bookmark forward. |
| `--fix` | Run `jj fix` over `reachable(@, mutable())` before anything else. |
| `--stage S` | Run stage `S` instead of `push`. |
| `--only NAME` | Run only this check. Repeatable, and each value may be comma-separated. |
| `--no-cache` | Ignore remembered passes. |
| `--jobs N` | Revisions checked in parallel. |
| `--verbose` | Stream each check's output. |
| `--dry-run` | Passed to jj. Reports what would be pushed and runs no checks. |
| `--help`, `-h` | jj-vet's help for `push`, wherever it appears. |

jj-vet matches these flags literally: `--stage=ci` is not recognised and goes
to `jj git push`, which refuses it. `push` never runs in strict mode.

In order, `jj push`:

1. snapshots the working copy;
2. with `--dry-run`, hands everything to `jj git push --dry-run` and stops;
3. moves the nearest bookmark forward, unless `--no-tug` (see below);
4. with no `jj-vet.toml`, or with `--no-verify`, runs `jj git push` and stops;
5. renders the policy into jj's configuration, and runs `jj fix` with `--fix`;
6. asks `jj git push --dry-run`, with your arguments, which commits it would
   publish;
7. runs the stage over the commits between the remote bookmarks and those
   targets;
8. runs `jj git push` with your arguments if every check passed.

If the dry run's output cannot be read, jj-vet says so, prints it, and checks
`heads(remote_bookmarks()..@)` instead. Deleting a bookmark publishes no code
and is not checked.

### Tugging

Before anything is resolved, `jj push` takes the nearest bookmarked commit at
or below `@-` and moves its bookmarks forward to the newest described commit at
or below `@`:

```text
heads(::@ & ~description(exact:""))
```

An undescribed commit on top, which `jj git push` would refuse to publish, is
passed over. When that revset has more than one head, as under a merge with
described commits on both sides, nothing moves and jj-vet names the candidates.
jj refuses to move a bookmark backwards, and jj-vet does not report that
refusal.

## `jj-vet checks`

```text
jj-vet checks [stage] [--json] [--vcs jj|git]
```

The enabled checks of a stage (default `push`), with their `doc`, without
running anything. `requires` and `skip-if` are not evaluated. `--json` prints
one line, `[{"check": …, "doc": …}]`, which is what the plan action reads.

## `jj-vet policy`

```text
jj-vet policy [file] [--json] [--vcs jj|git]
```

The policy with every default applied, and each check's cache identity.
Given a file, it reads that file alone and needs no repository; the flake
export uses this.

## `jj-vet init`

```text
jj-vet init [--force] [--vcs jj|git]
```

Write a commented `jj-vet.toml` at the repository root. It refuses to replace
an existing one unless `--force` is given.

## `jj-vet install`

```text
jj-vet install [--write [--repo]] [--on-path] [--quiet] [--format toml|nix|both] [--vcs jj|git]
```

In a jj repository, or outside any repository, prints the two jj aliases, as
TOML for `~/.config/jj/config.toml` and as home-manager configuration. Nothing
is written unless `--write` is given, which sets them with
`jj config set --user`. `--write` refuses when the user configuration file is a
symlink, as it is when a dotfile manager generates it.

With `--repo` as well, `--write` sets them with `jj config set --repo`, for the
repository you are in alone, whether or not the user configuration is a
symlink. jj loads them only when it finds that repository from the directory
it runs in, not through `-R`.

| Flag | Default | Meaning |
| --- | --- | --- |
| `--write` | | Write the aliases into the user configuration. |
| `--repo` | | With `--write`, write them into this repository's configuration instead. Refused without `--write`, and outside a jj repository. |
| `--on-path` | | Make the aliases, or the hooks, run `jj-vet` from `PATH`, not `nu` and `mod.nu` by absolute path. |
| `--quiet` | | Print nothing when it succeeds. Errors are still printed. |
| `--format` | `both` | `toml`, `nix` or `both`. Any other value is refused. |

`install` writes only what differs from what is there: an alias already set to
the same command, or a hook already as jj-vet would write it, is left alone. An
alias needing no change is not refused for living in a symlinked file. With
`--quiet`, this makes `install` safe to run every time a shell starts.

In a git repository it writes the `pre-push` and `commit-msg` hooks instead,
into the directory `git rev-parse --git-path hooks` names, which honours
`core.hooksPath`. A hook jj-vet wrote is replaced. If either hook exists and
jj-vet did not write it, neither is written, and the script jj-vet would have
written is printed for you to merge by hand; with `--quiet`, one line says so
instead. On Windows, `nu` must be on
`PATH`, or `install` refuses. `--write`, `--repo` and `--format` are ignored.

A hook names `nu` and `mod.nu` by absolute path, and falls back to the `nu`
and then the `jj-vet` on `PATH` when those have moved. With `--on-path`, it
runs the `jj-vet` on `PATH` alone. On Windows, where the hooks are written for
Nushell, `--on-path` is refused.

## `jj-vet completions`

```text
jj-vet completions [nushell] [--vet-alias vet] [--push-alias push]
```

Nushell `extern` declarations for the `jj vet` and `jj push` aliases, which
Nushell otherwise sees as plain arguments to `jj`, and for `jj-vet` run from
`PATH`. Returned as a string, so it pipes into `save`. Name your aliases with
the two flags if they differ. Only Nushell is supported.

What completes, here and in the Nushell module:

| Argument | Values |
| --- | --- |
| `--stage`, and the stage of `jj-vet checks` | the stages named in the nearest `jj-vet.toml` above the current directory, and `push` |
| `--only` | the checks of that policy, with their `doc`; after a comma, the ones not yet named |
| `--vcs` | `jj`, `git` |
| `--format` | `toml`, `nix`, `both` |
| the shell of `jj-vet completions` | `nushell` |

## `jj-vet doctor`

```text
jj-vet doctor [--strict] [--vcs jj|git]
```

Reports jj-vet's release and the `mod.nu` it runs from, the jj and Nushell
versions, which version control system drives the
repository, the checks of each stage, the formatters and bootstrap, whether
jj's rendered configuration is in sync, the toolchain, and which programs named
in `requires` are missing. Under jj it adds the aliases and whether the
repository is colocated; under git, the hooks' state and how many
`refs/jj/keep/` refs jj has left. It lists what remains from jj-ci, the tool's
former name. Without `--strict`, it exits 1 only when the policy cannot be
read.

| Flag | Meaning |
| --- | --- |
| `--strict` | Exit 1 on any problem the report shows, and name each one. |

The problems `--strict` fails on:

- a policy that cannot be read;
- under jj, a `vet` or `push` alias that is missing, or that names a program or
  a path that cannot be found;
- under git, a hook that is missing, that something else wrote, or whose paths
  have moved;
- jj's configuration for the repository declaring tables jj-vet writes, which
  every run would refuse;
- a program named in `requires` missing from the toolchain;
- anything left by jj-ci;
- running outside a jj or git repository.

It does not fail on what a run copes with: a repository that is not colocated,
no `jj-vet` on `PATH`, a devShell that falls back to `PATH`, or a rendered
configuration that the next run writes.

`doctor` writes nothing. When jj's rendered configuration is out of date, it
says so and leaves the rewrite to the next run. In a git repository where
nothing has run yet, it reports the jj repository jj-vet keeps inside `.git` as
not made yet. Where the policy names a devShell that no run has read yet, it
asks Nix for its environment and does not keep it.

## `jj-vet hook pre-push` and `jj-vet hook commit-msg`

What the installed git hooks run; not meant to be typed.

`pre-push` reads git's ref lines from standard input, so `nu` must be started
with `--stdin`. A hook that runs the `jj-vet` on `PATH`, which starts `nu`
without it, reads the lines itself and passes them with `--refs`. It runs the
`push` stage, not strict, over
`<remote>..<local>` for each ref, or over `remote_bookmarks()..<local>` for a
new branch. With no `jj-vet.toml`, it exits 0 at once.

`commit-msg <file>` runs every enabled check with `input = "description"`,
whatever its stages, on the message in `<file>`, after removing git's comment
lines and anything below a scissors line. A skip is never a failure here.

## Environment variables

| Variable | Read or set | Meaning |
| --- | --- | --- |
| `JJ_VET_VCS` | read | `jj` or `git`: which system drives the repository. `--vcs` takes precedence. |
| `JJ_COMMIT_ID`, `JJ_CHANGE_ID`, `JJ_WORKSPACE_ROOT` | set for checks in an isolated copy | Set by `jj run`. |
| `JJ_VET_PLAN` | set for checks in an isolated copy | Internal: the run's plan file. |
| `JJ_VET_ENTRY` | set by the GitHub action | The path of the action's `mod.nu`, for later steps of the job. |

## Files jj-vet writes

| Where | What |
| --- | --- |
| `.jj/jj-vet/` | the cache and the devShell environment cache |
| `.jj/run/` | in a jj repository: the copies `jj run` makes, kept between runs, and the bootstrap record of each (`default/<slot>/state/jj-vet-bootstrap`) |
| the file `jj config path --repo` names | the rendered block of filesets and formatters |
| `~/.config/jj/config.toml` | the aliases, with `install --write` only |
| the file `jj config path --repo` names | the aliases, with `install --write --repo` only |
| `.git/jj-vet/` | in a git repository: jj-vet's own jj repository (`shadow/`), the copies `jj run` makes in it (`shadow/.jj/run/`) with their bootstrap records, and its state |
| `.git/hooks/pre-push`, `.git/hooks/commit-msg` | in a git repository, with `install` |
| `refs/jj/keep/*` | in a git repository: refs jj creates for the commits it imports |
