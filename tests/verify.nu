#!/usr/bin/env -S nu --no-config-file
# Black-box checks for ae. Run: nu tests/verify.nu
# Every path is temporary: AL_FILE and AL_NU_OUT point into a fresh mktemp dir.

let tmp = (^mktemp -d | str trim)
$env.VTMP = $tmp
$env.AE = (($env.CURRENT_FILE | path dirname | path dirname) | path join "ae.nu")
$env.AL_FILE = ($tmp | path join "aliases.txt")
$env.AL_NU_OUT = ($tmp | path join "aliases.nu")
cp ($env.AE | path dirname | path join "aliases.txt") $env.AL_FILE

const LIMIT = "20"

# Run argv with a 20 second limit. Returns the exit code plus trimmed out and err.
def sh [...argv: string] {
    let tmo = (which timeout | get -o 0.path | default "")
    let r = (if $tmo == "" { do { ^$argv.0 ...($argv | skip 1) } | complete } else { do { ^$tmo $LIMIT ...$argv } | complete })
    { code: $r.exit_code, out: ($r.stdout | str trim), err: ($r.stderr | str trim) }
}

def ae [...args: string] { sh "nu" "--no-config-file" $env.AE ...$args }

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
    ["list" {||
        let t = (out "list")
        has $t "gs" "name"; has $t "git status -sb" "body"; has $t "git" "group"
    }]
    ["list --json" {||
        let r = (sh "nu" "--no-config-file" "-c" $"source ($env.AE); main list --json | to json")
        want ($r.code == 0) $r.err
        let rows = ($r.out | from json)
        want (($rows | length) >= 10) $"only ($rows | length) records"
        for col in [name body tag doc group] { want ($col in ($rows | first | columns)) $"no ($col) column" }
        want (($rows | where name == "gs" | get 0.tag) == "all") "gs is not tagged all"
    }]
    ["info" {||
        let t = (out "info" "gs")
        has $t "gs" "name"; has $t "git status -sb" "body"; has $t "shells: all" "tag line"
    }]
    ["set" {||
        let t = (out "set")
        has $t "groups:" "group list"; has $t "git" "group name"; has $t "repl" "group name"
    }]
    ["set GROUP" {||
        let t = (out "set" "git")
        has $t "gs" "alias"; lacks $t "rcap" "other group"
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
        let dry = (out "import" "--from" $f "--dry")
        has $dry "ii" "dry run"; lacks $dry "prose" "dry run drops prose"
        let t = (out "import" "--from" $f)
        has (data | str join (char nl)) "ii sh: echo imported" "data file"
        has $t "imported 1" "count"
        want (not (defs | str contains "gs sh")) "imported a name that exists"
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
            for n in ["gs" "list" "set"] { has $r.out $n "completion word" }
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
            for n in ["gs" "list"] { has $r.out $n "completed word" }
        } else { {skip: "fish not on PATH"} }
    }]
    ["complete nu" {||
        let recs = ((out "complete" "nu") | from nuon)
        want ($recs | describe | str starts-with "table") $"got ($recs | describe)"
        for n in ["list" "set" "init" "gs"] { want ($n in ($recs | get value)) $"($n) missing" }
    }]
    ["rm" {||
        has (open --raw $env.AL_FILE) "read the tail of a pane" "fixture doc line"
        has (out "rm" "rcap") "removed rcap" "report"
        want (not (data | any {|l| $l | str starts-with "rcap " })) "alias line left behind"
        lacks (open --raw $env.AL_FILE) "read the tail of a pane" "data file"; lacks (out "list") "rcap" "list"
    }]
    ["sync" {||
        let t = (out "sync"); want ($t =~ '^synced ') $"got ($t)"
        want ($env.AL_NU_OUT | path exists) "no output file"; has (defs) "def --wrapped zz" "new alias"
        let r = (sh "nu" "--no-config-file" "-c" ('source "' + $env.AL_NU_OUT + '"; zz'))
        want ($r.code == 0) $r.err; want ($r.out == "ok") $"zz printed ($r.out)"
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
