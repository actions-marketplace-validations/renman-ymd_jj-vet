use log.nu *
use jj.nu
use cache.nu
use plan.nu
use toolchain.nu
use tools.nu [JJ]

export def execute [
  repo: record # { backend, root, jj_root, git_dir }
  cfg: record
  stage: string
  revs: table
  tips: list<string>
  range: string
  self_cmd: list<string> # how to re-invoke jj-vet inside jj run
  opts: record # { no_cache, only, verbose, here, jobs, strict }
]: nothing -> int {
  let tc = (toolchain resolve $cfg $repo.root ($repo.jj_root | path join ".jj" "jj-vet") $opts.no_cache)
  if ($tc.note | is-not-empty) { warn $"toolchain: ($tc.note)\n  checks run from PATH instead" }
  if $tc.kind == "nix" { info $"checks run in the devShell ($tc.ref)" }
  let cfg = (toolchain apply $cfg $tc)

  let cache_dir = (cache dir $repo.jj_root)
  cache prune $cache_dir $cfg.checks

  let p = (plan build $cfg $stage $revs $tips $range $cache_dir $opts.only $opts.no_cache $tc)

  # Nothing to run is a green run, which on a remote runner is indistinguishable
  # from a stage that passed.
  if $opts.strict and ($p.skipped | is-empty) and ($p.entries | is-empty) {
    err $"strict: stage ($stage) selected no checks at all"
    return 1
  }

  mut results = []

  # A check that cannot run here is a hole in the gate, not a result. Locally
  # that is the point of `requires`; on a runner it is the whole coverage.
  # A `paths` skip below is different: the check ran and found nothing to do.
  for s in $p.skipped {
    let status = (if $opts.strict { "fail" } else { "skip" })
    verdict "—" $s.check $status $s.reason
    $results = ($results | append { check: $s.check, status: $status })
  }

  for e in ($p.entries | where state == "skip") {
    verdict $e.change $e.check "skip" $e.reason
    $results = ($results | append { check: $e.check, status: "skip" })
  }

  for e in ($p.entries | where state == "cached") {
    verdict $e.change $e.check "pass" "cached"
    $results = ($results | append { check: $e.check, status: "pass" })
  }

  let todo = ($p.entries | where state == "run")
  if ($todo | is-empty) {
    return (summary $results)
  }

  let by_name = ($cfg.checks | reduce --fold {} { |c, acc| $acc | insert $c.name $c })

  let local = (if $opts.here { $todo } else { $todo | where workspace })
  let isolated = (if $opts.here { [] } else { $todo | where { |e| not $e.workspace } })

  # Every check of a revision runs; the next revision only if this one held.
  for commit in ($revs | get commit | where { |c| $c in ($local | get commit) }) {
    mut broke = false
    for e in ($local | where commit == $commit) {
      let check = ($by_name | get $e.check)
      let job = (job $check $e)
      let r = (toolchain spawn $job.argv $repo.root $job.stdin $opts.verbose $tc)
      verdict $e.change $e.check $r.status (fmt-duration $r.seconds)
      if $r.status == "fail" and ($r.output | is-not-empty) { print $r.output }
      if $r.status == "pass" and $check.cache { cache store $cache_dir $check $e.commit }
      $results = ($results | append { check: $e.check, status: $r.status })
      if $r.status == "fail" { $broke = true }
    }
    if $broke { return (summary $results) }
  }

  if ($isolated | is-empty) {
    return (summary $results)
  }

  let scratch = ($repo.jj_root | path join ".jj" "jj-vet" "runs" (random chars --length 8))
  mkdir ($scratch | path join "results")

  let plan_file = ($scratch | path join "plan.json")
  {
    bootstrap: (if $cfg.bootstrap == null { null } else {
      $cfg.bootstrap | insert argv (toolchain argv $cfg.bootstrap.command [] true false)
    })
    cache_dir: $cache_dir
    results_dir: ($scratch | path join "results")
    verbose: $opts.verbose
    toolchain: $tc
    revisions: (
      $isolated
      | group-by commit
      | transpose commit entries
      | reduce --fold {} { |row, acc|
          $acc | insert $row.commit ($row.entries | each { |e|
            let check = ($by_name | get $e.check)
            { check: $e.check, change: $e.change, identity: $check.identity, cache: $check.cache }
            | merge (job $check $e)
          })
        }
    )
  } | to json | save --force --raw $plan_file

  let revset = ($isolated | get commit | uniq | str join " | ")
  let jobs = ([$opts.jobs 1] | math max)

  # --passthrough keeps the verdict lines live, at the cost of one job at a
  # time; -j is only honoured without it.
  let passthrough = (if $jobs == 1 { ["--passthrough"] } else { ["--jobs" ($jobs | into string)] })
  # --quiet keeps jj's own "Nothing changed." out of the report.
  let run_args = (
    ["run" "--quiet" "--ignore-changes" "--root"]
    ++ $passthrough
    ++ ["-r" $revset "--"]
    ++ $self_cmd
    ++ ["__revision"]
  )
  # No pipe: --passthrough hands the child the real terminal, so capturing jj
  # here would swallow every verdict line. jj's own stderr is set aside because
  # a failing check also makes jj report our plumbing by name; --verbose leaves
  # it attached, since the checks write there.
  let errfile = ($scratch | path join "jj-run.err")
  let ok = (with-env { JJ_VET_PLAN: $plan_file } {
    if $opts.verbose {
      try { ^$JJ ...$run_args; true } catch { false }
    } else {
      try { ^$JJ ...$run_args err> $errfile; true } catch { false }
    }
  })

  let collected = (
    ls ($scratch | path join "results")
    | get name
    | each { |f| open --raw $f | from json }
    | flatten
  )
  $results = ($results | append ($collected | select check status))

  let unreached = (
    ($isolated | length) - ($collected | length)
  )
  let jj_err = (if ($errfile | path exists) { open --raw $errfile | str trim } else { "" })
  rm -rf $scratch

  if (not $ok) and ($collected | where status == "fail" | is-empty) {
    err (if ($jj_err | is-empty) { "jj run failed before any check reported" } else { $jj_err })
    return 1
  }
  if $unreached > 0 {
    print $"  (ansi dark_gray)($unreached) check\(s) not reached — stopped at the first failing revision(ansi reset)"
  }
  summary $results
}

# Runs inside the isolated copy jj run prepared; everything it needs is in the
# plan file.
export def revision []: nothing -> int {
  let plan = (open --raw $env.JJ_VET_PLAN | from json)
  let commit = $env.JJ_COMMIT_ID
  let entries = ($plan.revisions | get -o $commit | default [])
  if ($entries | is-empty) { return 0 }

  if $plan.bootstrap != null {
    if not (bootstrap $plan) { return 1 }
  }

  # The nonzero exit is what stops jj run moving on to the next revision.
  mut results = []
  mut failed = false
  for e in $entries {
    let r = (toolchain spawn $e.argv $env.PWD $e.stdin $plan.verbose $plan.toolchain)
    verdict $e.change $e.check $r.status (fmt-duration $r.seconds)
    if $r.status == "fail" and ($r.output | is-not-empty) { print $r.output }
    if $r.status == "pass" and $e.cache {
      cache store $plan.cache_dir { name: $e.check, identity: $e.identity } $commit
    }
    $results = ($results | append { check: $e.check, status: $r.status })
    if $r.status == "fail" { $failed = true }
  }

  $results | to json | save --force --raw ($plan.results_dir | path join $"($commit).json")
  if $failed { 1 } else { 0 }
}

# What a check becomes for one revision: a description travels on stdin, and
# files are matched paths, never both.
def job [check: record, e: record]: nothing -> record {
  let stdin = (if $check.input == "description" { jj description $e.commit } else { null })
  {
    argv: (toolchain argv $check.command $e.files $check.pass-files ($stdin != null))
    stdin: $stdin
  }
}

# The copy has no gitignored state, but is reused between invocations, so this
# is paid once per fingerprint change, or toolchain change.
def bootstrap [plan: record]: nothing -> bool {
  # jj deletes the slot's state directory whenever it empties the copy (first
  # use, an interrupted run, --clean), so a record kept there goes with it.
  let marker = ($env.JJ_WORKSPACE_ROOT | path dirname | path join "state" "jj-vet-bootstrap")
  let want = (
    ($plan.bootstrap.command | to json --raw)
    + $plan.toolchain.hash
    + ($plan.bootstrap.fingerprint | each { |f|
        if ($f | path exists) { open --raw $f | hash sha256 } else { "absent" }
      } | str join "")
    | hash sha256 | str substring 0..15
  )
  let have = (if ($marker | path exists) { open --raw $marker | str trim } else { "" })
  if $have == $want { return true }

  let r = (toolchain spawn $plan.bootstrap.argv $env.PWD null false $plan.toolchain)
  if $r.status != "pass" {
    verdict ($env.JJ_CHANGE_ID | str substring 0..7) "bootstrap" "fail" "failed"
    print $r.output
    return false
  }
  verdict ($env.JJ_CHANGE_ID | str substring 0..7) "bootstrap" "pass" (fmt-duration $r.seconds)
  $want | save --force --raw $marker
  true
}
