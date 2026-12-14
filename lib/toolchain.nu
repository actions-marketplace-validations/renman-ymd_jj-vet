# Where a check's programs come from, and the one place a command from the
# policy becomes a process: a check, its skip-if and the bootstrap all go
# through `argv` and `spawn`.

use log.nu [warn]
use policy.nu [runs-nu]
use tools.nu [JJ GIT]

# Variables `nix develop` itself leaves alone: they describe the build sandbox,
# not the tools.
const IGNORED = [
  BASHOPTS HOME NIX_BUILD_TOP NIX_ENFORCE_PURITY NIX_LOG_FD NIX_REMOTE PPID SHELL SHELLOPTS
  SSL_CERT_FILE NIX_SSL_CERT_FILE TEMP TEMPDIR TERM TMP TMPDIR TZ UID PWD OLDPWD SHLVL
]

# The machine's PATH, unless the policy names a devShell and Nix is here to
# build it. A devShell that cannot be had falls back to PATH, saying why in
# `note`. `apply` folds the toolchain into each check's identity, so that a pass
# is never reused across toolchains.
export def resolve [
  cfg: record
  root: string # the repository root, which a relative reference starts from
  state: string # where jj-vet keeps state for this repository
  fresh: bool # ignore anything remembered
  --read-only # remember nothing new
]: nothing -> record {
  if ($cfg | get -o toolchain) == null { return (on-path "") }
  if (which nix | is-empty) {
    return (on-path $"the policy names the devShell ($cfg.toolchain), and Nix is not installed here")
  }

  let flake = (locate $cfg.toolchain $root)
  let saved = ($state | path join "toolchain" $"($flake.key).json")
  let vars = (if (not $fresh) and ($saved | path exists) {
    open $saved
  } else {
    warn-on-copy $cfg.toolchain $flake.ref
    let r = (
      ^nix --extra-experimental-features "nix-command flakes" print-dev-env --json $flake.ref
      | complete
    )
    if $r.exit_code != 0 {
      let why = ($r.stderr | str trim | lines | last 5 | str join "\n  ")
      return (on-path $"nix could not build the devShell ($cfg.toolchain):\n  ($why)")
    }
    let v = ($r.stdout | from json | get variables)
    if not $read_only {
      mkdir ($saved | path dirname)
      $v | to json --raw | save --force --raw $saved
    }
    $v
  })

  let exported = (
    $vars
    | transpose name v
    | where { |r| $r.v.type == "exported" and $r.name not-in $IGNORED }
    | reduce --fold {} { |r, acc| $acc | insert $r.name $r.v.value }
  )
  let shell_path = ($exported | get -o PATH | default "" | split row (char esep) | where { |p| $p != "" })
  {
    kind: "nix"
    ref: $cfg.toolchain
    env: ($exported | reject -o PATH | insert PATH ($shell_path ++ $env.PATH))
    hash: ($exported | to json --raw | hash sha256 | str substring 0..15)
    note: ""
  }
}

def on-path [note: string]: nothing -> record {
  { kind: "path", ref: null, env: {}, hash: "", note: $note }
}

# What Nix is given for the policy's reference, and the key its environment is
# remembered under. A reference starting with `.` is relative to the repository
# root. Nix reads a bare absolute path as git+file when it sits in a git work
# tree, copying only tracked files, and as path: otherwise, copying the whole
# directory. A jj repository without .git keeps its tracked files in jj's git
# store, so the flake is read from there instead, at the working copy's commit.
def locate [given: string, root: string]: nothing -> record {
  let path_ref = (absolute-ref $given $root)
  let as_path = { ref: $path_ref, key: (key $path_ref (flake-files $path_ref)) }
  let dir = ($path_ref | split row "#" | first)
  let rel = (try { $dir | path relative-to ($root | path expand) } catch { null })
  if (
    not ($given | str starts-with ".") or $rel == null
    or ($given | split row "#" | first | str contains "?")
    or (in-git-tree $dir) or not ($root | path join ".jj" | path exists)
  ) {
    return $as_path
  }
  let store = (jj-store $root)
  if $store == null { return $as_path }

  let query = (["allRefs=1"] ++ (if $rel == "" { [] } else { [$"dir=($rel | url encode)"] }) | str join "&")
  let url = $"git+file://($store.dir | url encode)"
  let fragment = ($given | split row "#" | skip 1)
  {
    ref: ([$"($url)?rev=($store.commit)&($query)"] ++ $fragment | str join "#")
    key: (key ([$"($url)?($query)"] ++ $fragment | str join "#") [(tree-of $store $rel)])
  }
}

def absolute-ref [given: string, root: string]: nothing -> string {
  if not ($given | str starts-with ".") { return $given }
  let parts = ($given | split row "#")
  let dir = ($root | path join ($parts | first) | path expand)
  [$dir] ++ ($parts | skip 1) | str join "#"
}

# jj's git store and the working copy's commit in it, or null where jj cannot
# say, as in a repository with another backend.
def jj-store [root: string]: nothing -> any {
  let dir = (^$JJ --ignore-working-copy -R $root git root | complete)
  let commit = (^$JJ --ignore-working-copy -R $root log --no-pager --no-graph -r @ -T commit_id | complete)
  if $dir.exit_code != 0 or $commit.exit_code != 0 { return null }
  { dir: ($dir.stdout | str trim), commit: ($commit.stdout | str trim) }
}

# The flake directory's tree at that commit, so that a file the flake imports
# from beside it counts as much as flake.nix; the commit itself where git
# cannot say.
def tree-of [store: record, rel: string]: nothing -> string {
  let r = (try {
    ^$GIT -C $store.dir rev-parse --verify --quiet $"($store.commit):($rel)" | complete
  } catch { null })
  if $r != null and $r.exit_code == 0 { $"tree ($r.stdout | str trim)" } else { $"commit ($store.commit)" }
}

# Where jj's git store could not be used, that whole directory includes .jj/.
def warn-on-copy [given: string, ref: string]: nothing -> nothing {
  let dir = ($ref | split row "#" | first)
  if not (($dir | path join ".jj") | path exists) or (in-git-tree $dir) { return }
  warn ($"($given) is a path flake, so Nix copies all of ($dir), .jj/ included, each time it changes."
    + "\n  A devShell in a flake of its own, in a subdirectory such as ./nix#ci, copies only that.")
}

def in-git-tree [dir: string]: nothing -> bool {
  let parts = ($dir | path split)
  0..(($parts | length) - 1)
  | each { |i| $parts | first ($i + 1) | path join | path join ".git" }
  | any { |p| $p | path exists }
}

def key [ref: string, inputs: list<string>]: nothing -> string {
  [$ref $nu.os-info.name $nu.os-info.arch ...$inputs] | str join "\n" | hash sha256 | str substring 0..15
}

# The flake's own files are what can change the shell, and its lock pins the
# rest; --no-cache evaluates it again regardless.
def flake-files [ref: string]: nothing -> list<string> {
  let dir = ($ref | split row "#" | first)
  ["flake.nix" "flake.lock"]
  | each { |f| $dir | path join $f }
  | each { |f| if ($f | path exists) { open --raw $f | hash sha256 } else { "absent" } }
}

export def apply [cfg: record, tc: record]: nothing -> record {
  if ($tc.hash | is-empty) { return $cfg }
  $cfg | update checks { |p|
    $p.checks | each { |c|
      $c | update identity ($c.identity + $tc.hash | hash sha256 | str substring 0..15)
    }
  }
}

# Whether a check can run on this machine at all: properties of the machine,
# so evaluated once per run rather than per revision.
export def status [c: record, tc: record]: nothing -> record {
  let missing = (missing $c $tc)
  if ($missing | is-not-empty) {
    return { check: $c.name, status: "missing", reason: $"not on PATH: ($missing | str join ', ')" }
  }
  if $c.skip-if != null {
    let r = (spawn (argv $c.skip-if [] true false) $env.PWD null false $tc)
    if $r.status == "pass" {
      return { check: $c.name, status: "skip", reason: $c.skip-reason }
    }
  }
  { check: $c.name, status: "ok", reason: "" }
}

export def missing [c: record, tc: record]: nothing -> list<string> {
  with-env $tc.env { $c.requires | where { |bin| which $bin | is-empty } }
}

# Nushell code becomes the body of a `main` run by the nu running jj-vet, so
# that `$files` holds the matched paths and `$in` the description. A .nu
# script runs under that same nu, needing no shebang and no executable bit.
export def argv [command: any, files: list<string>, pass_files: bool, stdin: bool]: nothing -> list<string> {
  let shell = ([$nu.current-exe "--no-config-file"] ++ (if $stdin { ["--stdin"] } else { [] }))
  if ($command | describe) == "string" {
    return ($shell ++ ["-c" $"def main [...files: string] {\n($command)\n}" "--"] ++ $files)
  }
  let placed = (place $command $files $pass_files)
  if (runs-nu $command) { $shell ++ $placed } else { $placed }
}

export def spawn [
  argv: list<string>
  cwd: string
  stdin: any # string for input = "description", otherwise null
  verbose: bool
  tc: record
]: nothing -> record {
  let started = (date now)
  # Script mode sets FILE_PWD to jj-vet's own directory, and a child nu that
  # inherits it resolves relative paths, as nu-check does, from there. Nushell
  # refuses to hide it from 0.117 on, so children are given their own directory.
  let conversions = ($env.ENV_CONVERSIONS? | default {} | merge {
    FILE_PWD: { from_string: {|s| $s }, to_string: {|_| $cwd } }
  })
  let result = (with-env ($tc.env | merge { ENV_CONVERSIONS: $conversions }) {
    hide-env -i PROCESS_PATH
    cd $cwd
    if $verbose {
      # `complete` would capture the output --verbose exists to stream.
      let code = (try {
        if $stdin == null {
          ^($argv | first) ...($argv | skip 1)
        } else {
          $stdin | ^($argv | first) ...($argv | skip 1)
        }
        0
      } catch { 1 })
      { exit_code: $code, out: "" }
    } else {
      let r = (if $stdin == null {
        ^($argv | first) ...($argv | skip 1) | complete
      } else {
        $stdin | ^($argv | first) ...($argv | skip 1) | complete
      })
      { exit_code: $r.exit_code, out: (($r.stdout + $r.stderr) | str trim) }
    }
  })

  {
    status: (if $result.exit_code == 0 { "pass" } else { "fail" })
    seconds: (((date now) - $started) / 1sec)
    output: $result.out
  }
}

# `$files` marks where the matched paths go, and is dropped when there are
# none; otherwise they are appended.
def place [command: list<string>, files: list<string>, pass_files: bool]: nothing -> list<string> {
  let given = (if $pass_files { $files } else { [] })
  if ("$files" in $command) {
    $command | each { |a| if $a == "$files" { $given } else { [$a] } } | flatten
  } else {
    $command ++ $given
  }
}
