# What a policy says about which checks run, and on what: the keys of
# docs/reference/policy.md, and the flags of `jj vet` that narrow or widen them.
#
# None of it depends on the backend, so every case here uses a jj repository,
# which is the cheaper of the two to build.

const HERE = path self "."
use $"($HERE)/harness.nu" *

export def policy-cases []: nothing -> list<record> {
  [
    {
      name: "a green result is remembered until the commit changes"
      run: {|ctx|
        let log = ($ctx.dir | path join "count.log")
        let work = (jj-policy-repo ($ctx.dir | path join "repo") ((header) + (counter "count" $log)))

        assert-ok (jj-vet $work [vet]) "the first run passes"
        assert-eq (runs $log) 1 "having run the check"

        let again = (jj-vet $work [vet])
        assert-ok $again "the second run passes"
        assert-eq (runs $log) 1 "without running it again"
        assert-in "cached" (verdict-of $again.out "count") "and says the verdict was remembered"

        assert-ok (jj-vet $work [vet --no-cache]) "--no-cache passes too"
        assert-eq (runs $log) 2 "by running the check after all"

        write-files $work { "a.txt": "one\n" }
        assert-ok (jj-vet $work [vet]) "a run over the rewritten commit passes"
        assert-eq (runs $log) 3 "and runs the check: what was remembered was another commit"
      }
    }

    {
      name: "a remembered pass outlives edits that cannot change its verdict"
      run: {|ctx|
        let log = ($ctx.dir | path join "count.log")
        let other = ($ctx.dir | path join "other.log")
        let body = ((header) + (counter "count" $log))
        # The policy is read from the working copy; checking @- keeps the edits
        # below out of the commit being checked.
        let work = (jj-policy-repo ($ctx.dir | path join "repo") $body)
        jj-ok $work [new]

        assert-ok (jj-vet $work [vet -r "@-"]) "the first run passes"
        assert-eq (runs $log) 1 "having run the check"

        policy $work ("# a comment\n" + $body + (counter "other" $other))
        assert-ok (jj-vet $work [vet -r "@-"]) "a run after a comment and another check passes"
        assert-eq (runs $log) 1 "without running the check again"
        assert-eq (runs $other) 1 "while the new check runs"

        policy $work ((header) + (counter "count" $log "scope = \"each\""))
        assert-ok (jj-vet $work [vet -r "@-"]) "a run after the check itself changed passes"
        assert-eq (runs $log) 2 "by running it again"
      }
    }

    {
      name: "a command written as a string is Nushell code, given $files and $in"
      run: {|ctx|
        let files = ($ctx.dir | path join "files.log")
        let message = ($ctx.dir | path join "message.log")
        let body = ((header) + r#'
[filesets]
WATCHED = 'root-glob:"src/**"'

[checks.listed]
command = '''
$files | str join (char newline) | save --force --raw @FILES@
'''
paths = ["WATCHED"]
cache = false

[checks.described]
command = '''
$in | save --force --raw @MESSAGE@
'''
input = "description"
cache = false
'#
          | str replace "@FILES@" $"r#'($files)'#" | str replace "@MESSAGE@" $"r#'($message)'#")
        let work = (jj-policy-repo ($ctx.dir | path join "repo") $body)
        write-files $work { "src/a.txt": "a\n", "src/b.txt": "b\n", "other.txt": "o\n" }

        assert-ok (jj-vet $work [vet]) "both checks pass"
        (assert-eq (open --raw $files | lines | each { |l| $l | path split | last } | sort) ["a.txt" "b.txt"]
          "$files holds the matched paths")
        assert-eq (open --raw $message | str trim) "feat: policy" "and $in the description"
      }
    }

    {
      name: "a .nu script runs under jj-vet's own nu, with the matched paths as arguments"
      run: {|ctx|
        let log = ($ctx.dir | path join "script.log")
        let work = (jj-policy-repo ($ctx.dir | path join "repo") ((header) + r#'
[filesets]
SCRIPTS = 'root-glob:"scripts/**"'

[checks.script]
command = ["scripts/count.nu"]
paths = ["SCRIPTS"]
cache = false
'#))
        write-files $work {
          "scripts/count.nu": ("def main [...files: string] { $files | length | save --force '" + $log + "' }\n")
        }

        assert-ok (jj-vet $work [vet]) "the script passes, with no shebang or executable bit"
        assert-eq (open --raw $log | into int) 1 "and was handed the file it is in"
      }
    }

    {
      name: "Nushell code resolves a relative path from the revision, not from jj-vet"
      run: {|ctx|
        let work = (jj-policy-repo ($ctx.dir | path join "repo") ((header) + r#'
[filesets]
NU = 'root-glob:"**/*.nu"'

[checks.parse]
command = "for f in $files { nu-check --debug $f }"
paths = ["NU"]
cache = false
'#))
        write-files $work { "a.nu": "def main [] { 1 }\n" }

        assert-ok (jj-vet $work [vet]) "nu-check finds a relative path in an isolated copy"
        assert-ok (jj-vet $work [vet --here]) "and in the working copy"
      }
    }

    {
      name: "a policy's devShell is where its checks run, read once from Nix"
      skip: {|ctx| no-nix-here }
      run: {|ctx|
        let shell = (stub-shell $ctx.dir false)
        let work = (jj-policy-repo ($ctx.dir | path join "repo") (shell-policy))

        with-env { PATH: ($env.PATH | prepend $shell.bin) } {
          let first = (jj-vet $work [vet])
          assert-ok $first "the check passes, given the devShell's tool and variable"
          assert-in "devShell ./nix#ci" $first.out "saying where it ran"
          assert-eq (recorded $shell.calls | length) 1 "Nix was asked once"

          assert-ok (jj-vet $work [vet]) "a second run passes"
          assert-eq (recorded $shell.calls | length) 1 "from the environment it remembered"

          assert-ok (jj-vet $work [vet --no-cache]) "--no-cache passes too"
          assert-eq (recorded $shell.calls | length) 2 "having asked Nix again"
        }
      }
    }

    {
      name: "a devShell Nix cannot build falls back to PATH, saying so"
      skip: {|ctx| no-nix-here }
      run: {|ctx|
        let shell = (stub-shell $ctx.dir true)
        let work = (jj-policy-repo ($ctx.dir | path join "repo") (shell-policy))

        with-env { PATH: ($env.PATH | prepend $shell.bin) } {
          let r = (jj-vet $work [vet])
          assert-in "checks run from PATH instead" $r.out "the fallback is announced"
          assert-in "no such devShell" $r.out "with what Nix said"
          (assert-in "not on PATH: only-in-the-shell" (verdict-of $r.out "inside")
            "and a tool only the devShell had is missing from PATH")
        }
      }
    }

    {
      name: "without .git, a devShell in a subdirectory is read from jj's git store at @"
      skip: {|ctx| no-nix-here }
      run: {|ctx|
        let shell = (stub-shell $ctx.dir false)
        let work = (jj-policy-repo ($ctx.dir | path join "repo") (shell-policy))

        with-env { PATH: ($env.PATH | prepend $shell.bin) } {
          let r = (jj-vet $work [vet])
          assert-ok $r "the check passes in the devShell"
          let store = (jj-ok $work [git root])
          (assert-eq (asked-for $shell.calls)
            $"git+file://($store)?rev=(commit-of $work '@')&allRefs=1&dir=nix#ci"
            "Nix reads the working copy's commit from jj's store, in the flake's directory")
          assert-not-in "path flake" $r.out "and nothing warns about copying a directory"
        }
      }
    }

    {
      name: "without .git, a devShell at the root is read from jj's git store, not copied with .jj/"
      skip: {|ctx| no-nix-here }
      run: {|ctx|
        let shell = (stub-shell $ctx.dir false)
        let work = (jj-policy-repo ($ctx.dir | path join "repo") (shell-policy ".#ci"))

        with-env { PATH: ($env.PATH | prepend $shell.bin) } {
          let r = (jj-vet $work [vet])
          assert-ok $r "the check passes in the devShell"
          let store = (jj-ok $work [git root])
          (assert-eq (asked-for $shell.calls) $"git+file://($store)?rev=(commit-of $work '@')&allRefs=1#ci"
            "Nix reads the working copy's whole tree from jj's store")
          assert-not-in "path flake" $r.out "and nothing warns about copying the repository"
        }
      }
    }

    {
      name: "a devShell read from jj's store is read again when its flake's directory changes"
      skip: {|ctx| no-nix-here }
      run: {|ctx|
        let shell = (stub-shell $ctx.dir false)
        let work = (jj-policy-repo ($ctx.dir | path join "repo") (shell-policy))
        write-files $work { "nix/flake.nix": "{ outputs = _: { }; }\n", "nix/shells.nix": "{ }\n" }

        with-env { PATH: ($env.PATH | prepend $shell.bin) } {
          assert-ok (jj-vet $work [vet]) "the first run passes"
          assert-eq (recorded $shell.calls | length) 1 "Nix was asked once"

          write-files $work { "README.md": "elsewhere\n" }
          assert-ok (jj-vet $work [vet]) "a run after a change outside the flake's directory passes"
          assert-eq (recorded $shell.calls | length) 1 "from the environment it remembered"

          write-files $work { "nix/shells.nix": "{ changed = true; }\n" }
          assert-ok (jj-vet $work [vet]) "a run after a file beside flake.nix changed passes"
          assert-eq (recorded $shell.calls | length) 2 "having asked Nix again"
        }
      }
    }

    {
      name: "a devShell outside the repository is a path flake, as Nix would read it"
      skip: {|ctx| no-nix-here }
      run: {|ctx|
        let shell = (stub-shell $ctx.dir false)
        let work = (jj-policy-repo ($ctx.dir | path join "repo") (shell-policy "../shared#ci"))

        with-env { PATH: ($env.PATH | prepend $shell.bin) } {
          assert-ok (jj-vet $work [vet]) "the check passes in the devShell"
          (assert-eq (asked-for $shell.calls) $"($ctx.dir | path join 'shared' | path expand)#ci"
            "Nix is given the directory's absolute path")
        }
      }
    }

    {
      name: "in a colocated repository a relative devShell stays a path, which Nix reads through git"
      skip: {|ctx| no-nix-here }
      run: {|ctx|
        let shell = (stub-shell $ctx.dir false)
        let work = (jj-colocated ($ctx.dir | path join "repo"))
        policy $work (shell-policy)
        git-commit $work "feat: policy" {}

        with-env { PATH: ($env.PATH | prepend $shell.bin) } {
          assert-ok (jj-vet $work [vet]) "the check passes in the devShell"
          (assert-eq (asked-for $shell.calls) $"($work | path join 'nix' | path expand)#ci"
            "Nix is given the directory's absolute path")
        }
      }
    }

    {
      name: "--only runs the named checks and no others"
      run: {|ctx|
        let work = (jj-policy-repo ($ctx.dir | path join "repo") ((header) + (passing-check) + (failing-check)))

        assert-fails (jj-vet $work [vet]) "the whole stage fails"

        let only = (jj-vet $work [vet --only fine])
        assert-ok $only "--only fine passes"
        assert-eq (verdict-of $only.out "broken") "" "the other check never reported"

        let both = (jj-vet $work [vet --only "fine,broken"])
        assert-fails $both "a comma-separated list runs each of them"
      }
    }

    {
      name: "scope tip visits the published tip, scope each every commit"
      run: {|ctx|
        let tip = ($ctx.dir | path join "tip.log")
        let each = ($ctx.dir | path join "each.log")
        let work = (jj-policy-repo ($ctx.dir | path join "repo") (
          (header)
          + (counter "tip" $tip "cache = false")
          + (counter "every" $each "cache = false\nscope = \"each\"")
        ))
        jj-ok $work [new -m "feat: second"]
        write-files $work { "a.txt": "one\n" }
        jj-ok $work [new -m "feat: third"]
        write-files $work { "b.txt": "two\n" }

        assert-ok (jj-vet $work [vet]) "vet passes over three commits"
        assert-eq (runs $tip) 1 "the default scope ran once, on the tip"
        assert-eq (runs $each) 3 "scope each ran on all three"
      }
    }

    {
      name: "a description check outside the workspace still reads the description"
      run: {|ctx|
        let log = ($ctx.dir | path join "message.log")
        let work = (jj-policy-repo ($ctx.dir | path join "repo") (
          (header) + (capture $log) + "workspace = false\n"
        ))

        assert-ok (jj-vet $work [vet]) "vet passes"
        assert-eq (captured $log) "feat: policy" "and the check was handed the description"
      }
    }

    {
      name: "a paths check is skipped when nothing it watches changed"
      run: {|ctx|
        let log = ($ctx.dir | path join "files.log")
        let work = (jj-policy-repo ($ctx.dir | path join "repo") (
          (header) + (files-check $log 'root-glob:"**/*.txt"')
        ))
        jj-ok $work [new -m "feat: prose"]
        write-files $work { "notes.md": "nothing a .txt check watches\n" }

        let skipped = (jj-vet $work [vet --stage ci -r "@"])
        assert-ok $skipped "a run that matched nothing passes"
        assert-in "no file matched WATCHED" (verdict-of $skipped.out "files") "saying why it skipped"
        assert-eq (recorded $log) [] "and the command never ran"

        write-files $work { "a.txt": "one\n", "sub/b.txt": "two\n" }
        assert-ok (jj-vet $work [vet --stage ci -r "@"]) "a run that matched passes"
        (assert-eq (recorded-paths $log | sort) ["a.txt" "sub/b.txt"]
          "and the command was handed the files that matched, and only those")
      }
    }

    {
      name: "a tip check over a branch that merged its base in sees the branch's own changes"
      run: {|ctx|
        let log = ($ctx.dir | path join "files.log")
        let work = (jj-policy-repo ($ctx.dir | path join "repo") (
          (header) + (files-check $log 'root-glob:"**/*.txt"')
        ))
        jj-ok $work [new -m "feat: main side"]
        write-files $work { "main.txt": "main\n" }
        jj-ok $work [bookmark create main -r "@"]
        jj-ok $work [new -m "feat: branch" "@-"]
        write-files $work { "branch.txt": "branch\n" }
        jj-ok $work [new -m "merge main into the branch" "@" "main"]
        write-files $work { "merge.txt": "merge\n" }

        assert-ok (jj-vet $work [vet --stage ci -r "main..@"]) "vet passes over the merge"
        (assert-eq (recorded-paths $log | sort) ["branch.txt" "merge.txt"]
          "and the check saw what the branch and the merge changed, not what main brought in")
      }
    }

    {
      name: "requires and skip-if skip a check, and --strict fails it instead"
      run: {|ctx|
        let work = (jj-policy-repo ($ctx.dir | path join "repo") ((header) + r#'
[checks.tooled]
command = "true"
requires = ["jj-vet-test-no-such-tool"]
stages = ["ci"]

[checks.gated]
command = "exit 1"
skip-if = "true"
skip-reason = "not on this machine"
stages = ["ci"]
'#))

        let lenient = (jj-vet $work [vet --stage ci])
        assert-ok $lenient "both checks are skipped, and the stage passes"
        (assert-in "not on PATH: jj-vet-test-no-such-tool" (verdict-of $lenient.out "tooled")
          "the missing tool is named")
        (assert-in "not on this machine" (verdict-of $lenient.out "gated")
          "and skip-if gives the reason the policy wrote")

        let strict = (jj-vet $work [vet --stage ci --strict])
        assert-fails $strict "--strict fails the same stage"
        assert-in "failed" $strict.out "as a failure, not a skip"
        assert-in "tooled" $strict.out "of the check that could not run"
      }
    }

    {
      name: "--strict refuses a stage that selects nothing"
      run: {|ctx|
        let work = (jj-policy-repo ($ctx.dir | path join "repo") ((header) + (passing-check)))

        assert-ok (jj-vet $work [vet --stage nightly]) "a stage no check names is a green run"

        let strict = (jj-vet $work [vet --stage nightly --strict])
        assert-fails $strict "which --strict refuses"
        assert-in "stage nightly selected no checks at all" $strict.out "by name"
      }
    }

    {
      name: "an invalid policy is refused, saying what is wrong with it"
      run: {|ctx|
        let work = (jj-policy-repo ($ctx.dir | path join "repo") ((header) + (passing-check)))

        for bad in [
          { body: "[checks.fine]\ncommand = \"true\"\nbogus = 1\n", says: "[checks.fine] of jj-vet.toml has a key jj-vet does not know: bogus", at: "bogus = 1" }
          { body: "[nonsense]\nkey = 1\n", says: "The top level of jj-vet.toml has a key jj-vet does not know: nonsense", at: "[nonsense]" }
          { body: "[checks.fine]\nstages = [\"push\"]\n", says: "[checks.fine] has no command", at: "stages = [\"push\"]" }
          { body: "[checks.fine]\ncommand = 3\n", says: "[checks.fine] command is neither a string nor a list", at: "command = 3" }
          { body: "[format.tidy]\ncommand = \"tidy\"\npatterns = [\"all()\"]\n", says: "[format.tidy] command is not a list", at: "command = \"tidy\"" }
          { body: "[checks.fine]\ncommand = \"true\"\nscope = \"all\"\n", says: "[checks.fine] scope is \"all\", which jj-vet does not know", at: "scope = \"all\"" }
          { body: "[checks.fine]\ncommand = \"true\"\ninput = \"diff\"\n", says: "[checks.fine] input is \"diff\", which jj-vet does not know", at: "input = \"diff\"" }
          { body: "[format.tidy]\ncommand = [\"tidy\"]\n", says: "[format.tidy] has no patterns", at: "command = [\"tidy\"]" }
          { body: "[checks.fine\ncommand = \"true\"\n", says: "jj-vet.toml is not valid TOML", at: "expected `]`" }
        ] {
          policy $work ((header) + $bad.body)
          let r = (jj-vet $work [vet])
          assert-fails $r $"vet refuses a policy where ($bad.says)"
          let said = ($r.out | unwrapped)
          assert-in $bad.says $said "and says so"
          assert-in $bad.at $said "pointing at the line in jj-vet.toml"
        }

        let doctor = (jj-vet $work [doctor])
        assert-fails $doctor "doctor fails on it as well"
        assert-in "invalid" (doctor-field $doctor.out "policy") "and marks the policy invalid"
      }
    }

    {
      name: "bootstrap prepares the isolated copy, once per fingerprint"
      run: {|ctx|
        let log = ($ctx.dir | path join "boot.log")
        let work = (jj-policy-repo ($ctx.dir | path join "repo") ((header) + (r#'
[bootstrap]
command = '''
"boot\n" | save --append --raw @LOG@
touch deps.marker
'''
fingerprint = ["deps.lock"]

[checks.deps]
command = '''
if not ("deps.marker" | path exists) { exit 1 }
'''
cache = false
'# | str replace "@LOG@" $"r#'($log)'#")))
        # Ignored, as node_modules or target/ would be: jj run keeps what is
        # ignored between runs and puts everything else back as committed.
        write-files $work { "deps.lock": "one\n", ".gitignore": "deps.marker\n" }

        let first = (jj-vet $work [vet])
        assert-ok $first "the check finds what bootstrap left in the copy"
        assert ((verdict-of $first.out "bootstrap") != "") "and bootstrap reported"
        assert-eq (runs $log) 1 "having run once"

        assert-ok (jj-vet $work [vet]) "a second run passes"
        assert-eq (runs $log) 1 "without bootstrapping again: the copy is reused"

        write-files $work { "deps.lock": "two\n" }
        assert-ok (jj-vet $work [vet]) "a run after the fingerprint changed passes"
        assert-eq (runs $log) 2 "and bootstraps again"
      }
    }

    {
      name: "bootstrap runs again in a copy jj emptied"
      run: {|ctx|
        let log = ($ctx.dir | path join "boot.log")
        let work = (jj-policy-repo ($ctx.dir | path join "repo") ((header) + (r#'
[bootstrap]
command = '''
"boot\n" | save --append --raw @LOG@
touch deps.marker
'''

[checks.deps]
command = '''
if not ("deps.marker" | path exists) { exit 1 }
'''
cache = false
'# | str replace "@LOG@" $"r#'($log)'#")))
        write-files $work { ".gitignore": "deps.marker\n" }

        assert-ok (jj-vet $work [vet]) "the first run passes"
        assert-eq (runs $log) 1 "having bootstrapped once"

        # What an interrupted run leaves behind: a slot without its tree state,
        # which jj empties before it uses it again.
        let slots = ($work | path join ".jj" "run" "default")
        for slot in (ls $slots | where type == dir | get name) {
          rm --force ($slot | path join "state" "tree_state")
        }
        assert-ok (jj-vet $work [vet]) "a run after an interrupted one passes"
        assert-eq (runs $log) 2 "having bootstrapped the emptied copy"

        rm --recursive $slots
        assert-ok (jj-vet $work [vet]) "a run after the copies were deleted passes"
        assert-eq (runs $log) 3 "having bootstrapped the new copy"
      }
    }
  ]
}

# Nix does not run on Windows, so jj-vet never asks it for a devShell there.
def no-nix-here []: nothing -> any {
  if (is-windows) { "Nix does not run on Windows, which always uses PATH" } else { null }
}

def shell-policy [toolchain: string = "./nix#ci"]: nothing -> string {
  $"[jj-vet]\nversion = 1\ntoolchain = \"($toolchain)\"\n" + r#'

[checks.inside]
command = "if $env.JJ_VET_TEST_SHELL? != 'yes' { exit 1 }"
requires = ["only-in-the-shell"]
cache = false
'#
}

# A `nix` on PATH that answers print-dev-env the way Nix does, with a PATH that
# holds a tool nothing else has and one exported variable, and logs each call.
def stub-shell [dir: string, fails: bool]: nothing -> record {
  let bin = ($dir | path join "stub-bin")
  let tools = ($dir | path join "shell-tools")
  let calls = ($dir | path join "nix-calls.log")
  let env_json = ({
    bashFunctions: {}
    variables: {
      PATH: { type: "exported", value: $tools }
      JJ_VET_TEST_SHELL: { type: "exported", value: "yes" }
      HOME: { type: "exported", value: "/homeless-shelter" }
      out: { type: "var", value: "/nix/store/not-a-real-path" }
    }
  } | to json --raw)

  write-files $tools { "only-in-the-shell": "#!/bin/sh\nexit 0\n" }
  make-executable $tools "only-in-the-shell"
  write-files $bin {
    nix: ([
      "#!/bin/sh"
      $"echo \"$*\" >> '($calls)'"
      (if $fails { "echo 'error: no such devShell' >&2; exit 1" } else { "" })
      $"cat <<'EOF'\n($env_json)\nEOF"
    ] | str join "\n")
  }
  make-executable $bin "nix"
  { bin: $bin, calls: $calls }
}

# The flake reference of the stub's last call, percent-decoded as Nix reads it.
def asked-for [calls: string]: nothing -> string {
  recorded $calls | last | split row " " | last | url decode
}
