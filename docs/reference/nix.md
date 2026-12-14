---
title: Nix flake
weight: 4
---

The repository is a flake. Nothing in jj-vet needs Nix; the flake packages it,
tests it, and offers a home-manager module and a way to turn a policy into
flake checks. For installation steps, see [Install jj-vet](../how-to/install.md).

Systems: `x86_64-linux`, `aarch64-linux`, `aarch64-darwin`. nixpkgs dropped
Intel macOS after 26.05, so the flake does not offer it.

## Outputs

| Output | What it is |
| --- | --- |
| `packages.<system>.default` | `bin/jj-vet`, and the Nushell module in `share/jj-vet` |
| `apps.<system>.default` | runs `bin/jj-vet` |
| `overlays.default` | adds `pkgs.jj-vet`, built against the jj and git of the nixpkgs it is applied to |
| `homeModules.default` | the home-manager module, below |
| `lib.checks`, `lib.source` | the flake export, below |
| `devShells.<system>.ci` | the toolchain of jj-vet's own policy |
| `checks.<system>` | the package, its `shellHook` run in a git and a jj repository (`shell-hook`), the regression suite in five groups (`tests-git`, `tests-jj`, `tests-both`, `tests-policy`, `tests-setup`), and jj-vet's own `ci` stage as `vet-<check>` |

## The package

The package brings its own jj and git. Every call jj-vet makes names them by
store path, and the executable also puts them first on `PATH`, so the checks it
runs see the same two. The build fails if any call to jj or git escapes that
rewriting. The package refuses a jj older than 0.44.0 and a Nushell older than
0.115.0 when it is evaluated, the same floors jj-vet checks when it runs.

Its arguments can be overridden, for example to use your own jj:

```nix
pkgs.jj-vet.override { jujutsu = pkgs.jujutsu; }
```

The version is the release in `lib/version.nu` followed by the date of the
flake's last change, as in `2.4.0-unstable-2026-12-14`.

### `shellHook`

`pkgs.jj-vet.shellHook`, or `packages.<system>.default.shellHook`, is a string
for a devShell's `shellHook`:

```sh
/nix/store/…-jj-vet-…/bin/jj-vet install --write --repo --quiet || true
```

In a jj repository it sets the `vet` and `push` aliases for that repository; in
a git repository it writes the hooks. Each names this package by store path,
and each start of the shell writes them again if that path has changed. It
prints nothing unless something fails, and a failure does not stop the shell
from starting. See [Use Nix for tools and flake checks](../how-to/nix.md#wire-jj-vet-into-a-devshell).

## The home-manager module

```nix
{
  imports = [ inputs.jj-vet.homeModules.default ];
  programs.jj-vet.enable = true;
}
```

| Option | Default | Effect |
| --- | --- | --- |
| `programs.jj-vet.enable` | `false` | Installs the package. |
| `programs.jj-vet.package` | the package, built against `programs.jujutsu.package` and `programs.git.package` | |
| `programs.jj-vet.jujutsu.enable` | `programs.jujutsu.enable` | Adds the `vet` and `push` aliases to `programs.jujutsu.settings`. |
| `programs.jj-vet.jujutsu.enableNushellCompletions` | `true` | Generates and sources Nushell completions for the two aliases, when `jujutsu.enable` is on. |
| `programs.jj-vet.enableNushellIntegration` | home-manager's default for Nushell integrations | Adds `use <package>/share/jj-vet` to the Nushell configuration. |

The module does nothing for git. Git hooks belong to each repository, and the
only way to install them everywhere at once, `core.hooksPath`, would silence
the hooks repositories already have. Run `jj-vet install` in each git
repository you want gated.

## `lib.checks`

Turns one stage of a policy into flake checks.

```nix
checks.x86_64-linux = jj-vet.lib.checks {
  pkgs = nixpkgs.legacyPackages.x86_64-linux;
  src = jj-vet.lib.source ./.;
  toolchain = self.devShells.x86_64-linux.ci;
};
```

| Argument | Default | Meaning |
| --- | --- | --- |
| `pkgs` | required | The nixpkgs to build with. |
| `src` | required | The source tree. Pass it through `lib.source`. |
| `stage` | `"ci"` | The stage to export. |
| `policy` | `"jj-vet.toml"` | The policy's path inside `src`. |
| `toolchain` | `null` | A devShell whose `nativeBuildInputs`, `buildInputs` and `propagatedBuildInputs` go on each build's `PATH`. The policy's own `toolchain` key is not read here. |
| `setup` | `""` | Shell code run in the source copy before the check, to bring in what `[bootstrap]` would have fetched. |
| `exclude` | `[]` | Check names to leave out. |

It returns an attribute set with one derivation per check, named
`jj-vet-<check>`. Each derivation runs
`jj-vet vet --stage <stage> --only <check> --here --strict --no-cache` in a
fresh jj repository made from `src`. The repository has no parent commit, so
every file counts as changed and `paths` matches everything. A skip is a
failure.

Only enabled checks of the stage with `input = "files"` are exported: a build
has no commit message. `[bootstrap]` never runs, since a Linux build has no
network.

The policy is read by jj-vet itself, inside a derivation, through import from
derivation. Evaluating the checks therefore builds jj-vet first; evaluating
another system's checks needs a builder for that system; and a Nix configured
with `allow-import-from-derivation = false` cannot use `lib.checks`.

## `lib.source`

`lib.source ./.` is the directory without any `.jj` or `.git`, so that a jj
operation does not change the source and rebuild every check.
