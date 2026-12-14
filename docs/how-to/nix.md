---
title: Use Nix for tools and flake checks
weight: 5
---

Nix is never required by jj-vet. Where you have it, it can do two things for a
policy: provide the programs its checks run, and run its checks as flake
checks. A project's devShell can also set jj-vet up for everyone who enters
it.

## Run the checks in a devShell

Name a devShell in the policy:

```toml
[jj-vet]
version = 1
toolchain = "./nix#ci"
```

Where Nix is installed, every check, every `skip-if` and `requires` lookup, and
the bootstrap then run in that devShell's environment, as `nix develop` would
give it, with your own `PATH` after the devShell's. The same file works where
Nix is missing, on Windows for one: the checks run from `PATH` there, and the
run starts with a warning saying so. `--strict` does not fail because of that
fallback, but it still fails a check whose program is missing from `PATH`.

The reference is a flake reference. One starting with `.` is resolved from the
root of the repository; any other, such as `github:owner/repo#ci`, is passed to
Nix as it is.

jj-vet reads the devShell's environment once, with `nix print-dev-env`, and
reuses it until the flake changes, or until you pass `--no-cache`. The
environment is part of each check's identity in the cache, so updating
`flake.lock` forgets exactly the passes that ran with the old tools.

What counts as a change depends on where the flake is:

- For a flake inside a jj repository that is not colocated, a change to any
  file jj tracks in the flake's directory: any tracked file for `.#ci`, only
  those under `nix/` for `./nix#ci`.
- Anywhere else, a change to the flake's `flake.nix` or `flake.lock`. A
  devShell defined in a file the flake imports needs `--no-cache` after you
  edit that file.

### In a jj repository that is not colocated

Nix reads a flake inside a git work tree through git, copying only the files
git tracks, and any other flake as a plain directory, copying all of it. A jj
repository that is not colocated has no `.git`, so jj-vet hands Nix the
repository's own git store instead, the one `jj git root` prints, at the
working copy's commit. Nix copies only the files jj tracks: never `.jj/`, nor
anything jj ignores. A flake that needs an ignored file therefore cannot be
evaluated, and the checks run from `PATH`, with Nix's error in the warning.

A reference to a directory outside the repository is still read as a plain
directory. [Decision 0008](../adr/0008-a-relative-toolchain-is-read-from-jjs-git-store.md)
records why.

### In GitHub Actions

The [GitHub action](github-actions.md) installs Nix when the policy names a
toolchain and the runner has none, on Linux and on arm64 macOS. Windows and
Intel macOS runners run the checks from `PATH`. Set the action's `nix` input to
`false` to skip the installation everywhere.

## Run a stage as flake checks

If you already run `nix flake check`, jj-vet's flake can turn a stage of your
policy into flake checks, one per check:

```nix
{
  inputs.jj-vet.url = "github:renman-ymd/jj-vet";

  outputs = { self, nixpkgs, jj-vet }: {
    checks.x86_64-linux = jj-vet.lib.checks {
      pkgs = nixpkgs.legacyPackages.x86_64-linux;
      src = jj-vet.lib.source ./.;
      toolchain = self.devShells.x86_64-linux.ci;
    };
  };
}
```

Each check of the `ci` stage becomes a derivation named `jj-vet-<check>`,
which runs that one check with jj-vet, strictly, over the whole source.

A few things differ from a run in a repository:

- There is no parent commit to compare with, so every file counts as changed
  and `paths` matches everything.
- Description checks are left out, since a build has no commit message.
- `[bootstrap]` never runs, since a build has no network. Fetch what it would
  install with Nix, and bring it in with `setup`, shell code run in the source
  copy first, such as `setup = "ln -s ${nodeModules} node_modules";`.
- The policy's `toolchain` is not read. Pass the devShell as `toolchain`
  instead; its packages go on each build's `PATH`.
- A skip fails the build. Leave out checks that cannot run in a sandbox, such
  as those that need a network or a Docker daemon, with `exclude`.

`lib.source ./.` is your source without `.jj` and `.git`, so that a jj
operation does not change the source and rebuild every check.

jj-vet reads the policy with its own code, inside a derivation, and Nix imports
the result while it evaluates. Evaluating the checks therefore builds jj-vet
first, evaluating another system's checks needs a builder for that system, and
a Nix configured with `allow-import-from-derivation = false` cannot use
`lib.checks`. [Decision 0007](../adr/0007-flake-export-reads-the-policy-through-ifd.md)
records why.

The [Nix reference](../reference/nix.md#libchecks) lists every argument.

## Wire jj-vet into a devShell

The package carries a `shellHook` that sets jj-vet up each time the shell
starts: in a jj repository it sets the `jj vet` and `jj push` aliases for that
repository alone, and in a git repository it writes the hooks. With jj-vet's
overlay applied:

```nix
devShells.default = pkgs.mkShellNoCC {
  packages = [ pkgs.jj-vet ];
  shellHook = pkgs.jj-vet.shellHook;
};
```

Without the overlay, use `jj-vet.packages.${system}.default` in both places.

The aliases and hooks name the devShell's jj-vet by store path, and each start
of the shell writes them again when that path has changed, so they follow the
jj-vet the flake pins. After a garbage collection, until the shell starts
again, a hook falls back to the `jj-vet` on `PATH`; an alias does not. The
`shellHook` prints nothing unless something fails, such as a git hook another
tool wrote, and the shell starts either way.

The package puts `jj-vet` on the shell's `PATH` and nothing else. jj-vet runs
its own jj, git and Nushell, by store path, so the hooks need nothing more. The
`jj vet` and `jj push` aliases need one thing more: a `jj` to type them to. Add
`pkgs.jujutsu` to `packages` if the shell should provide it. Completions are
not part of this either, since Nushell reads them from its own configuration:
[Install jj-vet](install.md#with-nix) shows how to load the module there.

The overlay builds jj-vet against the jj and Nushell of the nixpkgs it is
applied to, and refuses any older than jj-vet supports. To see which it runs,
use `jj-vet doctor`: a `jj` on the shell's `PATH` may be another one.
`jj-vet doctor --strict` exits 1 on any problem it reports, for a check or a CI
step to run.
