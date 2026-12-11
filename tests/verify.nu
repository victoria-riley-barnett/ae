#!/usr/bin/env -S nu --no-config-file
# Black-box checks for ae. Run: nu tests/verify.nu
# Every path is temporary: AL_FILE and AL_NU_OUT point into a fresh mktemp dir.

let tmp = (^mktemp -d | str trim)
$env.VTMP = $tmp
$env.AE = (($env.CURRENT_FILE | path dirname | path dirname) | path join "ae.nu")
$env.AL_FILE = ($tmp | path join "aliases.txt")
$env.AL_NU_OUT = ($tmp | path join "aliases.nu")
$env.AL_CHEZMOI_SOURCE = ($tmp | path join "chezmoi")
cp ($env.AE | path dirname | path join "tests" "fixtures" "aliases.txt") $env.AL_FILE

const LIMIT = "20"

# Run argv with a 20 second limit. Returns the exit code plus trimmed out and err.
def sh [...argv: string] {
    let tmo = (which timeout | get -o 0.path | default "")
    let r = (if $tmo == "" { do { ^$argv.0 ...($argv | skip 1) } | complete } else { do { ^$tmo $LIMIT ...$argv } | complete })
    { code: $r.exit_code, out: ($r.stdout | str trim), err: ($r.stderr | str trim) }
}

def ae [...args: string] { sh "nu" "--no-config-file" $env.AE ...$args }

# Run ae with HOME and its config dirs pointed into a sandbox, so the
# startup files of the real user are never touched.
def ae-in [home: string, ...args: string] {
    let vars = [
        $"HOME=($home)"
        $"XDG_CONFIG_HOME=($home | path join 'config')"
        $"AL_FILE=($home | path join 'aliases.txt')"
        $"AL_NU_OUT=($home | path join 'aliases.nu')"
    ]
    sh "env" ...$vars "nu" "--no-config-file" $env.AE ...$args
}

def out-in [home: string, ...args: string] {
    let r = (ae-in $home ...$args)
    want ($r.code == 0) $"exit ($r.code): ($r.err)"
    $r.out
}

# The ae command line as a string, for use inside another shell.
def ae-cmd [] { "nu --no-config-file " + $env.AE }

# Run ae, fail the check on a non-zero exit, return stdout.
def out [...args: string] {
    let r = (ae ...$args)
    want ($r.code == 0) $"exit ($r.code): ($r.err)"
    $r.out
}

def want [cond: bool, msg: string] { if not $cond { error make { msg: $msg } } }

def has [text: string, part: string, what: string] {
    want ($text | str contains $part) $"($what) missing ($part)"
}

def lacks [text: string, part: string, what: string] {
    want (not ($text | str contains $part)) $"($what) still has ($part)"
}

def on-path [name: string] { (which $name | is-not-empty) }
def data [] { open --raw $env.AL_FILE | lines | each {|l| $l | str trim } }
def defs [] { open --raw $env.AL_NU_OUT }

# `eval "$(ae init SHELL)"; <does gs exist>; zz` must define gs and run it.
def init-check [bin: string, ...flags: string] {
    let probe = if $bin == "zsh" { "whence -w gs" } else { "type -t gs" }
    let r = (sh $bin ...$flags "-c" ('eval "$(' + (ae-cmd) + ' init ' + $bin + ')"; ' + $probe + '; zz'))
    want ($r.code == 0) $r.err
    let o = ($r.out | lines)
    has ($o | get 0) "function" "the function gs"
    want (($o | last) == "ok") $"zz printed ($o | last)"
}

# A body returns {skip: reason} to skip. A thrown error is a FAIL.
def check [name: string, body: closure] {
    let r = (try {
        let got = (do $body)
        if ($got | describe | str starts-with "record") and ("skip" in ($got | columns)) { $got } else { {} }
    } catch {|e| { fail: ($e.msg | lines | first | default "error") } })
    let cols = ($r | columns)
    let state = (if "fail" in $cols { "FAIL" } else if "skip" in $cols { "SKIP" } else { "PASS" })
    let reason = (if $state == "PASS" { "" } else if $state == "FAIL" { $r.fail } else { $r.skip })
    print (if $state == "PASS" { $"PASS ($name)" } else { $"($state) ($name): ($reason)" })
    { name: $name, state: $state }
}
let checks = [
    ["version" {||
        let v = (out "version"); want ($v =~ '^\d+\.\d+\.\d+$') $"bad version ($v)"
    }]
    ["path" {||
        want ((out "path") == ($env.AL_FILE | path expand)) "path does not name AL_FILE"
    }]
    ["find" {||
        let t = (out "find")
        has $t "gs" "name"; has $t "git status -sb" "body"; has $t "git" "group"
    }]
    ["bare ae shows the table" {||
        # No word prints the table. A `return` once dropped it.
        let t = (out)
        has $t "gs" "name"; has $t "git status -sb" "body"; has $t "git" "group"
    }]
    ["bare word searches" {||
        # No command named `fil`: the word goes to find, and the table comes back.
        let t = (out "fil")
        has $t "gd" "name"; has $t "rtail" "name"; lacks $t "gc" "unmatched name"
        let miss = (ae "zzz")
        want ($miss.code == 2) $"no match exited ($miss.code)"
        has $miss.err "no alias matches zzz" "message"
    }]
    ["find --json" {||
        let r = (sh "nu" "--no-config-file" "-c" $"source ($env.AE); main find --json | to json")
        want ($r.code == 0) $r.err
        let rows = ($r.out | from json)
        want (($rows | length) >= 5) $"only ($rows | length) records"
        for col in [name body tag doc group] { want ($col in ($rows | first | columns)) $"no ($col) column" }
        want (($rows | where name == "gs" | get 0.tag) == "all") "gs is not tagged all"
    }]
    ["info" {||
        let t = (out "info" "gs")
        has $t "gs" "name"; has $t "git status -sb" "body"; has $t "shells: all" "tag line"
    }]
    ["set" {||
        let t = (out "set")
        has $t "groups:" "group list"; has $t "git" "group name"; has $t "files" "group name"
    }]
    ["set GROUP" {||
        let t = (out "set" "git")
        has $t "gs" "alias"; lacks $t "rtail" "other group"
    }]
    ["test" {||
        want ((out "test" "gc ship it") == "git commit -m ship it") "float slot did not expand"
        want ((out "test" "g st") == "git st") "wordless body did not expand"
    }]
    ["doc" {||
        let t = (out "doc")
        has $t "## git" "group heading"; has $t "`gs`" "alias line"; has $t "status, short" "doc text"
    }]
    ["init --list" {||
        let t = (out "init" "--list"); want (($t | lines | length) == 4) $"got ($t)"; has $t "fish" "shell name"
    }]
    ["init FILE" {||
        let f = ($env.VTMP | path join "init-defs.nu")
        let t = (out "init" $f); want ($f | path exists) "no file written"; has $t "wrote" "report"
        want (not ($t | str contains "family")) $"a record leaked into the report: ($t)"
        let s = (sh "nu" "--no-config-file" "-c" ('source "' + $f + '"'))
        want ($s.code == 0) $s.err
    }]
    ["add" {||
        let t = (out "add" "zz" "echo ok")
        has (data | str join (char nl)) "zz echo ok" "data file"; has (defs) "def --wrapped zz" "nushell def"
        has $t "added zz" "report"
    }]
    ["add broken" {||
        let r = (ae "add" "bad" "nu: ls --nope")
        want ($r.code != 0) "a broken alias was accepted"
        want (not (data | any {|l| $l | str starts-with "bad " })) "bad was written anyway"
        has $r.err "breaks nu" "refusal message"
    }]
    ["import" {||
        let f = ($env.VTMP | path join "their-aliases")
        ["alias ii='echo imported'" "alias gs='git status'" "prose that is not an alias"] | str join (char nl) | save --force $f
        let dry = (out "import" $f "--dry")
        has $dry "ii" "dry run"; lacks $dry "prose" "dry run drops prose"
        let t = (out "import" $f)
        has (data | str join (char nl)) "ii sh: echo imported" "data file"
        has $t "imported 1" "count"
        want (not (defs | str contains "gs sh")) "imported a name that exists"
    }]
    ["import systems" {||
        let zsh = ($env.VTMP | path join "their-zshrc")
        let fish = ($env.VTMP | path join "their-fish.fish")
        let nuf = ($env.VTMP | path join "their-defs.nu")
        ["alias aa='echo a'" "alias -g G='| grep'" "# a comment" "alias incomplete"] | str join (char nl) | save --force $zsh
        ["abbr -a ff 'echo f'" "alias gg 'echo g'" "function multi" "    echo no" "end"] | str join (char nl) | save --force $fish
        ["alias nn = echo n" "alias nn2=echo n2" "def dd [] { echo d }" "def --wrapped ww [...args: string] { echo $args }" "export def ee [] { echo e }"] | str join (char nl) | save --force $nuf
        let t = (out "import" $zsh $fish $nuf)
        let blob = (data | str join (char nl))
        has $blob "aa sh: echo a" "bash alias"
        has $blob "ff fish: echo f" "fish abbr"
        has $blob "gg fish: echo g" "fish alias"
        has $blob "nn nu: echo n" "nushell alias"
        has $blob "dd nu: echo d" "nushell def"
        has $blob "nn2 sh: echo n2" "tight equals sign stays a shell alias"
        has $blob "ee nu: echo e" "exported def"
        want (not ($blob | str contains "G sh")) "imported a zsh global alias"
        want (not ($blob | str contains "ww")) "imported a def with nushell parameters"
        want (not ($blob | str contains "multi")) "imported a multi-line fish function"
        has $t "imported 7" "count"
        let tagged = (out-in ($env.VTMP | path join "home") "import" $zsh "--tag" "fish" "--dry")
        has $tagged "fish" "tag override"
    }]
    ["bash init" {||
        if (on-path "bash") { init-check "bash" "--noprofile" "--norc" } else { {skip: "bash not on PATH"} }
    }]
    ["zsh init" {||
        if (on-path "zsh") { init-check "zsh" "-f" } else { {skip: "zsh not on PATH"} }
    }]
    ["nu init" {||
        let f = ($env.VTMP | path join "nu-defs.nu")
        has (out "init" $f) "wrote" "report"
        let r = (sh "nu" "--no-config-file" "-c" ('source "' + $f + '"; zz'))
        want ($r.code == 0) $r.err; want ($r.out == "ok") $"zz printed ($r.out)"
    }]
    ["fish init" {||
        if (on-path "fish") {
            let f = ($env.VTMP | path join "check.fish")
            (out "init" "fish") | save --force $f
            let n = (sh "fish" "-n" $f); want ($n.code == 0) $"fish -n rejects the file: ($n.err)"
            let r = (sh "fish" "-c" ((ae-cmd) + ' init fish | source; functions -q gs; and zz'))
            want ($r.code == 0) $"gs not defined: ($r.err)"; has $r.out "ok" "zz output"
        } else { {skip: "fish not on PATH"} }
    }]
    ["complete bash" {||
        if (on-path "bash") {
            let code = 'eval "$(' + (ae-cmd) + ' complete bash)"; complete -p ae'
            let r = (sh "bash" "--noprofile" "--norc" "-c" $code); want ($r.code == 0) $r.err
            has $r.out "ae" "completion spec"
            for n in ["gs" "find" "set"] { has $r.out $n "completion word" }
        } else { {skip: "bash not on PATH"} }
    }]
    ["complete zsh" {||
        if (on-path "zsh") {
            let dir = ($env.VTMP | path join "fpath")
            mkdir $dir; (out "complete" "zsh") | save --force ($dir | path join "_ae")
            let code = 'fpath=(' + $dir + ' $fpath); autoload -Uz compinit; compinit -u; print -r -- "comps=$_comps[ae]"'
            let r = (sh "zsh" "-f" "-c" $code); want ($r.code == 0) $r.err
            want ($r.out | str ends-with "_ae") $"not registered: ($r.out)"
        } else { {skip: "zsh not on PATH"} }
    }]
    ["complete fish" {||
        if (on-path "fish") {
            let r = (sh "fish" "-c" ((ae-cmd) + ' complete fish | source; complete -C "ae "'))
            want ($r.code == 0) $r.err
            for n in ["gs" "find"] { has $r.out $n "completed word" }
        } else { {skip: "fish not on PATH"} }
    }]
    ["complete nu" {||
        let recs = ((out "complete" "nu") | from nuon)
        want ($recs | describe | str starts-with "table") $"got ($recs | describe)"
        for n in ["find" "set" "init" "gs"] { want ($n in ($recs | get value)) $"($n) missing" }
    }]
    ["rm" {||
        has (open --raw $env.AL_FILE) "read the tail of a file" "fixture doc line"
        has (out "rm" "rtail") "removed rtail" "report"
        want (not (data | any {|l| $l | str starts-with "rtail " })) "alias line left behind"
        lacks (open --raw $env.AL_FILE) "read the tail of a file" "data file"; lacks (out "find") "rtail" "find"
    }]
    ["sync" {||
        let t = (out "sync"); want ($t =~ '^synced ') $"got ($t)"
        want ($env.AL_NU_OUT | path exists) "no output file"; has (defs) "def --wrapped zz" "new alias"
        let r = (sh "nu" "--no-config-file" "-c" ('source "' + $env.AL_NU_OUT + '"; zz'))
        want ($r.code == 0) $r.err; want ($r.out == "ok") $"zz printed ($r.out)"
    }]
    ["install" {||
        let home = ($env.VTMP | path join "home")
        let bash = ($home | path join ".bashrc")
        let zsh = ($home | path join ".zshrc")
        let fish = ($home | path join "config" "fish" "config.fish")
        mkdir $home
        let dry = (out-in $home "install" "--dry")
        has $dry "no files written" "dry report"
        want (not ($bash | path exists)) "dry run wrote .bashrc"
        let t = (out-in $home "install" "--yes" "--shells" "bash,fish")
        has $t "wrote" "report"
        has (open --raw $bash) "# ae: aliases from" "marker line"
        has (open --raw $bash) "aliases.bash" "bash hook"
        has (open --raw $fish) "aliases.fish" "fish hook"
        want (not ($zsh | path exists)) "hooked a shell that was not picked"
        for f in ["aliases.bash" "aliases.fish" "aliases.nu"] {
            want (($home | path join $f) | path exists) $"no ($f) build"
        }
        has (open --raw ($home | path join "aliases.txt")) "git status -sb" "starter alias"
        let again = (out-in $home "install" "--yes" "--shells" "bash,fish")
        has $again "kept" "second run report"
        let marks = (open --raw $bash | lines | where {|l| $l | str starts-with "# ae: aliases from" } | length)
        want ($marks == 1) $"marker written ($marks) times"
        let bad = (ae-in $home "install" "--yes" "--shells" "tcsh")
        want ($bad.code != 0) "an unknown shell was accepted"
        has $bad.err "unknown shell" "message"
    }]
    ["entry" {||
        let w = ($env.AE | path dirname | path join "ae")
        want ($w | path exists) "no ae entry point"
        let h = (sh $w "-h")
        has $h.out "ae 0.1.0" "help from -h"
        want (not ($h.out | str contains "Input/output types")) "nushell's generated help leaked"
        let b = (sh $w "bogus")
        want ($b.code == 2) $"unknown word gave exit ($b.code)"
        has $b.err "no alias matches bogus" "message"
        want (not ($b.err | str contains "extra positional")) "nushell's parse error leaked"
    }]
    ["install.sh" {||
        let bin = ($env.VTMP | path join "bin")
        let here = ($env.AE | path dirname)
        let r = (sh "env" $"AE_BIN_DIR=($bin)" $"AE_URL=file://($env.AE)" $"AE_SH_URL=file://($here | path join 'ae')" "AE_SKIP_SETUP=1" "sh" ($here | path join "install.sh"))
        want ($r.code == 0) $r.err
        want (($bin | path join "ae") | path exists) "no ae command installed"
        want (($bin | path join "ae.nu") | path exists) "no ae.nu installed"
        has $r.out "installed" "report"
        let h = (sh ($bin | path join "ae") "-h")
        want ($h.code == 0) $h.err
        has $h.out "ae 0.1.0" "installed entry point help"
    }]
    ["help" {||
        let t = (out "help")
        for c in ["find" "add" "rm" "help"] { has $t $"ae ($c)" "help line" }
        for c in ["build" "install" "check"] { has $t $c "shells line" }
        for c in ["chezmoi" "complete" "version"] { has $t $c "store line" }
        has $t "the store" "store path line"
        has $t "the builds" "builds line"
        has (out "help" "build") "Write the build" "one command help"
        want ((ae "help" "nope").code == 2) "unknown command did not exit 2"
    }]
    ["help matches" {||
        # One table feeds the help, the completions, and the tests.
        let code = $"source ($env.AE); ae-commands | get name | to json"
        let names = ((sh "nu" "--no-config-file" "-c" $code).out | from json)
        let done = ((out "complete" "nu") | from nuon | get value)
        for n in $names { want ($n in $done) $"($n) is documented but not completed" }
        for n in ["gs" "find"] { want ($n in $done) $"($n) missing from completions" }
    }]
    ["empty store" {||
        let home = ($env.VTMP | path join "fresh")
        mkdir $home
        has (out-in $home) "ae help" "an empty store showed a table, not help"
    }]
    ["build" {||
        let home = ($env.VTMP | path join "home")
        let dir = $home
        for f in ["aliases.bash" "aliases.fish" "aliases.nu"] { rm --force ($dir | path join $f) }
        let first = (out-in $home "build")
        has $first "wrote" "first build"
        for f in ["aliases.bash" "aliases.fish" "aliases.nu"] {
            want (($dir | path join $f) | path exists) $"no ($f)"
        }
        let bash = (sh "bash" "--noprofile" "--norc" "-n" ($dir | path join "aliases.bash"))
        want ($bash.code == 0) $bash.err
        let again = (out-in $home "build")
        has $again "same" "second build rewrote the file"
        let one = (out-in $home "build" "nu" "--dry")
        has $one "aliases.nu" "dry build"; lacks $one "aliases.bash" "dry build picked every family"
        let bad = (ae-in $home "build" "tcsh")
        want ($bad.code == 2) $"unknown shell gave exit ($bad.code)"
    }]
    ["usage" {||
        want ((ae-in ($env.VTMP | path join "home") "add" "onlyname").code == 2) "add without a body did not exit 2"
        want ((ae-in ($env.VTMP | path join "home") "import").code == 2) "import without a file did not exit 2"
    }]
    ["chezmoi" {||
        let at = ($env.AL_CHEZMOI_SOURCE | path join "run_onchange_after_ae.sh.tmpl")
        let script = (out "chezmoi" "script")
        has $script "exec ae build" "run script"
        has $script "aliases hash: {{ include" "hash line"
        let before = (out "chezmoi")
        has $before ("source  " + $env.AL_CHEZMOI_SOURCE) "source line"
        has $before "(missing)" "script state"
        has (out "chezmoi" "add") "wrote" "report"
        want ($at | path exists) "no run script written"
        has (open --raw $at) "exec ae build" "run script body"
        has (open --raw $at) "sha256sum" "hash line in the file"
        want ((out "chezmoi") | str contains "(present)") "state still says missing"
        let again = (ae "chezmoi" "add")
        want ($again.code != 0) "an existing run script was overwritten"
        has $again.err "--force" "refusal message"
        has (out "chezmoi" "add" "--force") "wrote" "forced report"
    }]
    ["chezmoi off" {||
        let bin = ($env.VTMP | path join "bin")
        mkdir $bin
        ln -s (which nu | get 0.path) ($bin | path join "nu")
        let r = (sh "nu" "--no-config-file" "-c" ('hide-env AL_CHEZMOI_SOURCE; $env.PATH = ["' + $bin + '"]; ' + (ae-cmd) + ' chezmoi'))
        want ($r.code != 0) "state printed without a source directory"
        has $r.err "no chezmoi source directory" "message"
    }]

    ["doctor ok" {||
        let home = ($env.VTMP | path join "doctor")
        mkdir $home
        out-in $home "install" "--yes" | ignore
        let r = (ae-in $home "doctor")
        want ($r.code == 0) $"exit ($r.code): ($r.err)"
        has $r.out "ae: doctor" "report"
        has $r.out "  ok" "state column"
        lacks $r.out "  fail" "a good install failed a check"
        has $r.out "aliases" "store count"
    }]
    ["doctor no hook" {||
        # A store and its builds, no startup file hooked: every shell fails.
        let home = ($env.VTMP | path join "doctor-bare")
        mkdir $home
        cp $env.AL_FILE ($home | path join "aliases.txt")
        out-in $home "build" | ignore
        let r = (ae-in $home "doctor")
        want ($r.code == 1) $"exit ($r.code)"
        has $r.out "no marker" "missing hook"
        has $r.out "problem" "summary"
        lacks $r.err "Error:" "nu error"
    }]
    ["doctor no store" {||
        # Nothing installed at all: report missing, do not throw.
        let home = ($env.VTMP | path join "doctor-empty")
        mkdir $home
        let r = (ae-in $home "doctor")
        want ($r.code == 1) $"exit ($r.code)"
        has $r.out "missing build" "build state"
        has $r.out "missing" "store state"
        lacks $r.err "Error:" "nu error"
    }]
    ["doctor stale hook" {||
        # A hook line that names another file fails, even with the marker there.
        let home = ($env.VTMP | path join "doctor-stale")
        mkdir $home
        out-in $home "install" "--yes" | ignore
        let rc = ($home | path join ".bashrc")
        let lines = (open --raw $rc | lines)
        let at = ($lines | enumerate | where {|l| $l.item | str starts-with "# ae: aliases from" } | get 0.index)
        $lines | update ($at + 1) "source /tmp/old/aliases.bash" | str join (char nl) | save --force $rc
        let r = (ae-in $home "doctor")
        want ($r.code == 1) $"exit ($r.code)"
        has $r.out "out of date" "stale hook line"
    }]
    ["pick lists names" {||
        # No tty: the pipe path prints name and body, and nothing else.
        let r = (do { "" | ^nu --no-config-file $env.AE pick } | complete)
        want ($r.exit_code == 0) $r.stderr
        let t = ($r.stdout | str trim)
        has $t "gs" "name"; has $t "git status -sb" "body"
    }]
    ["pick pattern narrows" {||
        let r = (do { "" | ^nu --no-config-file $env.AE pick '^gs$' } | complete)
        want ($r.exit_code == 0) $r.stderr
        let rows = ($r.stdout | str trim | lines)
        want (($rows | length) == 1) $"got ($rows | length) rows"
        has ($rows | first) "gs" "name"; lacks ($rows | first) "gd" "unmatched name"
    }]
    ["pick no match exits 2" {||
        let r = (do { "" | ^nu --no-config-file $env.AE pick zzz } | complete)
        want ($r.exit_code == 2) $"exit ($r.exit_code)"
        has ($r.stderr | str trim) "no alias in zzz" "message"
        want (($r.stdout | str trim) == "") "no match printed rows"
    }]
    ["export" {||
        let t = (out "export")
        want ($t | str starts-with "[") $"stdout is not a list: ($t | str substring 0..<20)"
        let rows = ($t | from json)
        # The rm check ran earlier and took rtail out of the fixture.
        want (($rows | length) >= 8) $"only ($rows | length) records"
        for col in [group name tag doc body] { want ($col in ($rows | first | columns)) $"no ($col) column" }
        let gs = ($rows | where name == "gs" | get 0)
        want ($gs.body == "git status -sb") $"gs body is ($gs.body)"
        want ($gs.tag == "all") $"gs tag is ($gs.tag)"
        want ($gs.group == "git") $"gs group is ($gs.group)"
        want (($rows | where name == "sz" | get 0.tag) == "nu") "sz tag is not nu"
    }]
    ["export FILE" {||
        let p = ($env.VTMP | path join "export.json")
        let t = (out "export" $p)
        want ($t =~ '^wrote ') $"bad line ($t)"
        has $t "records)" "record count"
        want ($p | path exists) "no file"
        want ((open --raw $p | from json | length) >= 10) "the file is not the store"
        want ((open --raw $p | str ends-with (char nl))) "no final newline"
    }]
    ["export round trip" {||
        let a = (out "export")
        let dir = ($env.VTMP | path join "rt")
        mkdir $dir
        let json = ($dir | path join "in.json")
        let store = ($dir | path join "aliases.txt")
        let nus = ($dir | path join "aliases.nu")
        $a | save --force $json
        let vars = [$"AL_FILE=($store)" $"AL_NU_OUT=($nus)"]
        # An empty store takes every row, then exports the same text again.
        let r = (sh "env" ...$vars "nu" "--no-config-file" $env.AE "import" "--json" $json)
        want ($r.code == 0) $"exit ($r.code): ($r.err)"
        has $r.out "skipped 0" "import line"
        let b = (sh "env" ...$vars "nu" "--no-config-file" $env.AE "export")
        want ($b.code == 0) $b.err
        want ($a == $b.out) "the second export differs from the first"
        # A second import adds nothing, so the store stays as it is.
        let again = (sh "env" ...$vars "nu" "--no-config-file" $env.AE "import" "--json" $json)
        want ($again.code == 0) $again.err
        has $again.out "nothing to import" "second import line"
    }]
    ["import --json usage" {||
        let r = (ae "import" "--json")
        want ($r.code == 2) $"exit ($r.code)"
        has $r.err "usage: ae import --json FILE" "usage line"
    }]
    ["import --json rejects junk" {||
        let before = (open --raw $env.AL_FILE)
        let bad = ($env.VTMP | path join "junk.json")
        "this is not JSON" | save --force $bad
        let r = (ae "import" "--json" $bad)
        want ($r.code == 2) $"exit ($r.code)"
        has $r.err "JSON" "error text"
        want ((open --raw $env.AL_FILE) == $before) "the store changed"
    }]
    ["import --json reverts a broken body" {||
        let before = (open --raw $env.AL_FILE)
        let bad = ($env.VTMP | path join "breaks.json")
        [{name: "aebreakx", body: "echo 'unclosed", tag: "all", doc: "", group: ""}] | to json | save --force $bad
        let r = (ae "import" "--json" $bad)
        want ($r.code != 0) $"a broken body exited ($r.code)"
        want ((open --raw $env.AL_FILE) == $before) "the store changed"
    }]
    # Each name is new, and each home is its own store: no row leaks a name.
    ["add hash body" {||
        # A bare hash is refused. A glued hash is a word, and it survives.
        let home = ($env.VTMP | path join "add-hash")
        let bad = (ae-in $home "add" "hh" "echo" "a" "#" "b")
        want ($bad.code == 2) $"bare hash exited ($bad.code): ($bad.err)"
        has $bad.err "bare hash" "refusal message"
        lacks $bad.err "nu::" "nushell parse text"
        let store = ($home | path join "aliases.txt")
        let blob = (if ($store | path exists) { open --raw $store } else { "" })
        lacks $blob "hh echo" "refused body"
        let ok = (ae-in $home "add" "hg" "echo" "hi#")
        if $ok.code == 0 {
            has (open --raw $store) "hg echo hi#" "glued hash in the store"
        } else {
            want ($ok.code != 0) $"glued hash exited ($ok.code): ($ok.err)"
        }
    }]
    ["add self name" {||
        let home = ($env.VTMP | path join "add-self")
        let r = (ae-in $home "add" "loopy" "loopy" "sub")
        want ($r.code == 2) $"self name exited ($r.code): ($r.err)"
        has $r.err "calls itself" "refusal message"
        let store = ($home | path join "aliases.txt")
        let blob = (if ($store | path exists) { open --raw $store } else { "" })
        lacks $blob "loopy" "refused name"
    }]
    ["add existing name" {||
        # gs is in the starter store. The second add must not touch it.
        let r = (ae "add" "gs" "git status")
        want ($r.code != 0) $"existing name exited ($r.code)"
        has $r.err "exists" "refusal message"
        let mine = (data | where {|l| $l | str starts-with "gs " })
        want (($mine | length) == 1) $"gs lines: ($mine | length)"
        has ($mine | get 0) "git status -sb" "untouched body"
    }]
    ["add shadow" {||
        # ls is on PATH: the add warns, then saves.
        let home = ($env.VTMP | path join "add-shadow")
        let r = (ae-in $home "add" "ls" "echo" "shadow")
        want ($r.code == 0) $"shadow add exited ($r.code): ($r.err)"
        has $r.err "on PATH too" "warning"
        has $r.out "added ls" "report"
        has (open --raw ($home | path join "aliases.txt")) "ls echo shadow" "saved alias"
    }]
    ["add clean body" {||
        let home = ($env.VTMP | path join "add-clean")
        let r = (ae-in $home "add" "zz9" "echo" "nine")
        want ($r.code == 0) $"clean add exited ($r.code): ($r.err)"
        want (($r.err | str trim) == "") $"a clean add warned: ($r.err)"
        has $r.out "added zz9" "report"
        has (open --raw ($home | path join "aliases.txt")) "zz9 echo nine" "saved alias"
        has (open --raw ($home | path join "aliases.nu")) "def --wrapped zz9" "nushell def"
    }]
    ["add bad name" {||
        # The store line cannot carry a space, a colon, or a leading hash.
        let home = ($env.VTMP | path join "add-badname")
        for bad in ["a b" "a:b" "#x"] {
            let r = (ae-in $home "add" $bad "echo" "x")
            want ($r.code == 2) $"($bad) exited ($r.code): ($r.err)"
            has $r.err "is not a name" "refusal message"
        }
        let store = ($home | path join "aliases.txt")
        let blob = (if ($store | path exists) { open --raw $store } else { "" })
        lacks $blob "echo x" "refused names"
    }]
    ["bash reload" {||
        if (on-path "bash") {
            let home = ($env.VTMP | path join "reload-bash")
            mkdir $home
            out-in $home "install" "--yes" "--shells" "bash"
            let build = ($home | path join "aliases.bash")
            let probe = ($env.VTMP | path join "reload-probe.sh")
            # macOS bash 3.2 is the target, so probe it when it is there.
            let bash = (if ("/bin/bash" | path exists) { "/bin/bash" } else { "bash" })
            let lines = [
                '. "$HOME/.bashrc"'
                'echo "stamp=$_ae_stamp"'
                'echo "pc=$PROMPT_COMMAND"'
                'type -t zz9 >/dev/null 2>&1 && echo before-has || echo before-clean'
                'touch -t 200001010000 "$_ae_stamp"'
                ((ae-cmd) + ' add zz9 "echo reloaded"')
                'type -t zz9 >/dev/null 2>&1 && echo early-has || echo early-clean'
                'eval "$PROMPT_COMMAND"'
                'zz9'
                'eval "$PROMPT_COMMAND"'
                ('[ "' + $build + '" -nt "$_ae_stamp" ] && echo stamp-stale || echo stamp-after-build')
            ]
            $lines | str join (char nl) | save --force $probe
            let r = (sh "env" $"HOME=($home)" $"XDG_CONFIG_HOME=($home | path join 'config')" $"AL_FILE=($home | path join 'aliases.txt')" $"AL_NU_OUT=($home | path join 'aliases.nu')" $bash "--noprofile" "--norc" $probe)
            want ($r.code == 0) $"probe failed ($r.code): ($r.err)"
            has $r.out "stamp=" "the hook sets a stamp"
            has $r.out "_ae_reload" "PROMPT_COMMAND names the hook"
            has $r.out "before-clean" "the alias was there before the add"
            has $r.out "early-clean" "the build was read before the prompt"
            has $r.out "reloaded" "the prompt did not source the new build"
            has $r.out "stamp-after-build" "the stamp did not follow the build"
        } else {
            {skip: "bash not on PATH"}
        }
    }]
    ["reload syntax" {||
        let home = ($env.VTMP | path join "reload-syntax")
        mkdir $home
        out-in $home "install" "--yes" "--shells" "bash,zsh,fish"
        let bashrc = ($home | path join ".bashrc")
        let zshrc = ($home | path join ".zshrc")
        let fishrc = ($home | path join "config" "fish" "config.fish")
        if ((on-path "bash") and ($bashrc | path exists)) {
            let r = (sh "bash" "--noprofile" "--norc" "-n" $bashrc)
            want ($r.code == 0) $"bash rejects the hook: ($r.err)"
            if ("/bin/bash" | path exists) {
                let old = (sh "/bin/bash" "--noprofile" "--norc" "-n" $bashrc)
                want ($old.code == 0) $"bash 3.2 rejects the hook: ($old.err)"
            }
        }
        if ((on-path "zsh") and ($zshrc | path exists)) {
            let r = (sh "zsh" "-n" $zshrc)
            want ($r.code == 0) $"zsh rejects the hook: ($r.err)"
        }
        if ((on-path "fish") and ($fishrc | path exists)) {
            let r = (sh "fish" "-n" $fishrc)
            want ($r.code == 0) $"fish rejects the hook: ($r.err)"
        }
        if ((on-path "bash") and ($zshrc | path exists)) {
            let r = (sh "bash" "--noprofile" "--norc" "-n" $zshrc)
            want ($r.code == 0) $"bash rejects the zsh hook: ($r.err)"
        }
        if ((on-path "zsh") and ($bashrc | path exists)) {
            let r = (sh "zsh" "-n" $bashrc)
            want ($r.code == 0) $"zsh rejects the bash hook: ($r.err)"
        }
        if ($bashrc | path exists) {
            has (open --raw $bashrc) "_ae_reload" "bash hook"
        }
    }]
    ["install kept" {||
        let home = ($env.VTMP | path join "reload-kept")
        mkdir $home
        out-in $home "install" "--yes" "--shells" "bash"
        let rc = ($home | path join ".bashrc")
        let before = (open --raw $rc)
        let again = (out-in $home "install" "--yes" "--shells" "bash")
        has $again "kept" "second install"
        want ((open --raw $rc) == $before) "second install changed the rc"
        let marks = (open --raw $rc | lines | where {|l| $l | str starts-with "# ae: aliases from" } | length)
        want ($marks == 1) $"marker written ($marks) times"
    }]
    ["install updates an old hook" {||
        # An older ae wrote one source line, with no reload test.
        let home = ($env.VTMP | path join "hook-update")
        mkdir $home
        out-in $home "install" "--yes" "--shells" "bash"
        let rc = ($home | path join ".bashrc")
        let build = ($home | path join "aliases.bash")
        let lines = (open --raw $rc | lines)
        let at = ($lines | enumerate | where {|l| $l.item | str starts-with "# ae: aliases from" } | get 0.index)
        let old = $'[ -r "($build)" ] && . "($build)"'
        $lines | update ($at + 1) $old | str join (char nl) | save --force $rc
        let again = (out-in $home "install" "--yes" "--shells" "bash")
        has $again "updated" "second install"
        has (open --raw $rc) "_ae_reload" "hook line upgraded"
        has (out-in $home "install" "--yes" "--shells" "bash") "kept" "third install"
    }]
    ["fresh store has no blank first line" {||
        # The first write into a missing store starts at line one.
        let home = ($env.VTMP | path join "fresh-line")
        out-in $home "add" "fl" "echo" "x" | ignore
        let first = (open --raw ($home | path join "aliases.txt") | lines | first)
        want ($first == "fl echo x") $"first line is ($first | to nuon)"
    }]
    ["import keeps a closing brace" {||
        # `def f [] { if true { ls }}` closes with two braces. One is the body's.
        let f = ($env.VTMP | path join "brace.nu")
        "def bdef [] { if true { ls }}" | save --force $f
        let t = (out "import" $f "--dry")
        has $t "if true { ls }" "body kept its brace"
    }]
    ["same doc on two aliases" {||
        # Adjacent rows with the same doc line keep one line each, so a JSON
        # round trip returns the same docs.
        let dir = ($env.VTMP | path join "docs")
        mkdir $dir
        let src = ($dir | path join "src.txt")
        let dst = ($dir | path join "dst.txt")
        let json = ($dir | path join "docs.json")
        ["# same doc" "dd1 echo one" "# same doc" "dd2 echo two"] | str join (char nl) | save --force $src
        let a = (sh "env" $"AL_FILE=($src)" $"AL_NU_OUT=($dir | path join 'src.nu')" "nu" "--no-config-file" $env.AE "export")
        want ($a.code == 0) $a.err
        $a.out | save --force $json
        let r = (sh "env" $"AL_FILE=($dst)" $"AL_NU_OUT=($dir | path join 'dst.nu')" "nu" "--no-config-file" $env.AE "import" "--json" $json)
        want ($r.code == 0) $r.err
        let b = (sh "env" $"AL_FILE=($dst)" $"AL_NU_OUT=($dir | path join 'dst.nu')" "nu" "--no-config-file" $env.AE "export")
        want ($b.code == 0) $b.err
        want ($a.out == $b.out) "the second export lost a doc line"
    }]
    ["check reports a problem" {||
        # A gap in the slots makes `ae check` fail, and it names the alias.
        let dir = ($env.VTMP | path join "check-gap")
        mkdir $dir
        let store = ($dir | path join "aliases.txt")
        "gg git diff {0} {2}" | save --force $store
        let r = (sh "env" $"AL_FILE=($store)" $"AL_NU_OUT=($dir | path join 'aliases.nu')" "nu" "--no-config-file" $env.AE "check")
        want ($r.code == 1) $"exit ($r.code)"
        has $r.out "missing slot 1" "the problem line"
        has $r.out "gg" "the alias name"
    }]
    ["find a pattern that is not a regex" {||
        # `g[` has no regex meaning. It searches as plain text instead.
        let r = (ae "find" "g[")
        want ($r.code == 0) $"exit ($r.code): ($r.err)"
        want (not ($r.err | str contains "invalid_value")) "nushell's regex error leaked"
    }]
]

let results = ($checks | each {|c| check $c.0 $c.1 })
let count = {|state| $results | where state == $state | length }
let passed = (do $count "PASS")
let failed = (do $count "FAIL")
let skipped = (do $count "SKIP")
print ""
print $"($passed) passed, ($failed) failed, ($skipped) skipped"
if $failed > 0 { exit 1 }
