use tools.nu [JJ]

export const VERSION = "2.4.2"

# The latest Nushell release and the two minors before it: moved forward as
# Nushell releases, since it promises nothing between minors.
export const NUSHELL_FLOOR = [0 115 0]

# The first jj with `jj run --ignore-changes` and `--passthrough`.
export const JJ_FLOOR = [0 44 0]

export def require-nushell []: nothing -> nothing {
  let have = (version)
  if (older [$have.major $have.minor $have.patch] $NUSHELL_FLOOR) {
    error make --unspanned {
      msg: $"jj-vet needs Nushell ($NUSHELL_FLOOR | str join '.') or later, and this is ($have.version)."
      code: "jj-vet::version::unsupported"
      help: "The floor follows the three latest minor releases of Nushell. Run jj-vet with a newer nu."
    }
  }
}

export def require-jj []: nothing -> nothing {
  let floor = ($JJ_FLOOR | str join ".")
  let text = (try { ^$JJ --version | str trim } catch { "" })
  let found = ($text | parse --regex '(\d+)\.(\d+)\.(\d+)' | get -o 0)
  if $found == null {
    error make --unspanned {
      msg: $"jj-vet could not run `($JJ) --version`."
      code: "jj-vet::version::unsupported"
      help: $"jj-vet needs jj ($floor) or later on PATH."
    }
  }
  let have = ([$found.capture0 $found.capture1 $found.capture2] | into int)
  if (older $have $JJ_FLOOR) {
    error make --unspanned {
      msg: $"jj-vet needs jj ($floor) or later, and this is ($text)."
      code: "jj-vet::version::unsupported"
      help: "Install a newer jj, or put one ahead of this one on PATH."
    }
  }
}

def older [a: list<int>, b: list<int>]: nothing -> bool {
  for i in 0..2 {
    if ($a | get $i) != ($b | get $i) { return (($a | get $i) < ($b | get $i)) }
  }
  false
}
