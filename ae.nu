#!/usr/bin/env -S nu --no-config-file

# ae — aliases interop for bash, zsh, fish, and nushell.
#
#   ae                     list aliases
#   ae set                 describe the grouping system, and list the groups
#   ae set GROUP           list one group
#   ae init                print shell code for this shell
#   ae init FILE           write nushell defs to FILE
#   ae find PATTERN        search names, docs, and bodies
#   ae info NAME           the full definition of one alias
#
#   ae add NAME BODY...    append an alias
#   ae import --from FILE  add aliases from another shell's listing
#   ae rm NAME             remove an alias
#   ae test "gs -v"        preview what a line expands to
#
#   ae check [NAME...]     validate every alias, or only the ones named
#   ae doc                 markdown overview
#   ae path                print the data file path
#
# Data: $AL_FILE, else ~/.config/ae/aliases.txt
#
#   ## group
#   # doc line for the alias below it
#   name body              plain command words: installed into every shell
#   name nu: body          nushell only
#   name sh: body          bash and zsh only
#   name fish: body        fish only
#
# {0}, {1} are words. {1-} takes the rest of the line.

const VERSION = "0.1.0"
# One record per shell that ae writes code for.
#   name    the name on the command line and in a tag
#   family  shells that share output, so one renderer and one check serve both
#   mode    defs: the check sources the file; code: the shell parses it
#   check   argv that validates a file, with the path added last
# To add a shell, add a record here and a branch in ae-render.
def ae-targets [] {
    [
        { name: "nu", family: "nu", mode: "defs", check: ["nu" "--no-config-file" "-c"] }
        { name: "bash", family: "bash", mode: "code", check: ["bash" "--noprofile" "--norc" "-n"] }
        { name: "zsh", family: "bash", mode: "code", check: ["bash" "--noprofile" "--norc" "-n"] }
        { name: "fish", family: "fish", mode: "code", check: ["fish" "-n"] }
    ]
}

# The names ae accepts on the command line and in a tag.
def ae-shells [] { ae-targets | get name }

def ae-target [shell: string] {
    let t = (ae-targets | where name == $shell | get -o 0)
    if ($t | is-empty) {
        error make { msg: $'unknown shell ($shell). Use one of (ae-shells | str join ", ").' }
    }
    $t
}

# A tag names a shell, a family, or `sh` for the bash family.
def ae-tag-family [tag: string] {
    if $tag == "sh" { return "bash" }
    ae-targets | where name == $tag | get -o 0.family | default $tag
}

def ae-file [] {
    $env.AL_FILE? | default (
        ($env.XDG_CONFIG_HOME? | default ($nu.home-dir | path join ".config"))
        | path join "ae" "aliases.txt"
    )
}

# A tag decides which shells get an alias. No tag means every shell.
# Only a known shell name counts as a tag, so a body that opens with a word
# and a colon stays a body.
def ae-tag [body: string] {
    let m = ($body | parse --regex '^(?<tag>[A-Za-z][A-Za-z0-9_-]*):\s*(?<rest>.*)$' | first)
    let known = (ae-shells | append "sh" | append (ae-targets | get family))
    if ($m | is-empty) or ($m.tag not-in $known) {
        { tag: "all", body: ($body | str trim) }
    } else {
        { tag: $m.tag, body: ($m.rest | str trim) }
    }
}

def ae-tagged [a: record, shell: string] {
    $a.tag == "all" or (ae-tag-family $a.tag) == (ae-target $shell).family
}

# Read the data file into records: name, body, tag, doc, group, line.
def ae-parse [] {
    let file = (ae-file)
    if not ($file | path exists) { return [] }
    mut group = ""
    mut doc = ""
    mut rows = []
    for line in (open --raw $file | lines) {
        let t = ($line | str trim)
        if ($t | is-empty) {
            $doc = ""
            continue
        }
        if ($t | str starts-with "##") {
            $group = ($t | str replace --regex '^#+\s*' '')
            $doc = ""
            continue
        }
        if ($t | str starts-with "#") {
            $doc = ($t | str replace --regex '^#+\s*' '')
            continue
        }
        let row = ($t | parse --regex '^(?<name>[A-Za-z_][A-Za-z0-9_.-]*)\s+(?<body>.*)$' | first)
        if ($row | is-empty) { continue }
        let tagged = (ae-tag $row.body)
        $rows = ($rows | append {
            name: $row.name
            body: $tagged.body
            tag: $tagged.tag
            doc: $doc
            group: $group
            line: $t
        })
        $doc = ""
    }
    $rows
}

# {0} and {1-} slots: how many, and does the last one take the rest of the line.
def ae-slots [body: string] {
    let hits = (
        $body | parse --regex '\{(?<n>\d+)(?<tail>-)?\}'
        | each {|h| { n: ($h.n | into int), tail: ($h.tail == "-") } }
    )
    if ($hits | is-empty) { return { count: 0, tail: false } }
    {
        count: (($hits | get n | math max) + 1)
        tail: (($hits | where tail | length) > 0)
    }
}

# bash and zsh share this: functions, so slots and trailing words work.
def ae-to-sh [a: record] {
    let s = (ae-slots $a.body)
    mut body = $a.body
    for i in 0..<($s.count) {
        let n = ($i + 1 | into string)
        if $s.tail and $i == ($s.count - 1) {
            # A tail slot joins the words, so "$*" keeps them one argument.
            let v = (if $i == 0 { '$*' } else { '${*:' + $n + '}' })
            $body = ($body | str replace --all $'{($i)-}' ('"' + $v + '"'))
        } else {
            $body = ($body | str replace --all $'{($i)}' ('"$' + $n + '"'))
        }
    }
    if $s.count == 0 { $body = $'($body) "$@"' }
    ($a.name + '() { ' + $body + '; }')
}

def ae-to-fish [a: record] {
    let s = (ae-slots $a.body)
    mut body = $a.body
    for i in 0..<($s.count) {
        if $s.tail and $i == ($s.count - 1) {
            let v = (if $i == 0 { "$argv" } else { $"$argv[($i + 1)..-1]" })
            $body = ($body | str replace --all $'{($i)-}' $v)
        } else {
            $body = ($body | str replace --all $'{($i)}' $"$argv[($i + 1)]")
        }
    }
    if $s.count == 0 { $body = $'($body) $argv' }
    $"function ($a.name)\n    ($body)\nend"
}

# Nushell: a def per alias. Wrapped when words pass through, --env when the body
# leaves the directory behind.
def ae-to-nu [a: record] {
    let s = (ae-slots $a.body)
    mut body = $a.body
    mut sig = []
    if $s.count == 0 {
        $sig = ["...args: string"]
        $body = $'($body) ...$args'
    } else {
        let names = (0..<$s.count | each {|i| { name: $'w($i)', value: ('$' + $'w($i)') } })
        for i in 0..<$s.count {
            let n = ($names | get $i)
            if $s.tail and $i == ($s.count - 1) {
                $body = ($body | str replace --all $'{($i)-}' ('(' + $n.value + ' | str join " ")'))
                $sig = ($sig | append $'...($n.name): string')
            } else {
                $body = ($body | str replace --all $'{($i)}' $'($n.value)')
                $sig = ($sig | append $'($n.name): string')
            }
        }
    }
    let flags = ([
        (if $body =~ '^cd ' { "--env" } else { "" })
        (if ($s.count == 0) or $s.tail { "--wrapped" } else { "" })
    ] | where {|x| $x != "" } | each {|x| $'($x) ' } | str join "")
    $'def ($flags)($a.name) [($sig | str join " ")] { ($body) }'
}

# The whole file for one shell, checked by that shell before it is used.
# `only` limits the output to a set of rows, for `ae check NAME`.
def ae-render [shell: string, only?: list] {
    let shell = (ae-target $shell).family
    let rows = (if $only == null { ae-parse } else { $only } | where {|r| ae-tagged $r $shell })
    let head = $'# ae ($VERSION): generated from (ae-file). Do not edit.'
    let code = (
        $rows | each {|r|
            match $shell {
                "bash" => (ae-to-sh $r)
                "fish" => (ae-to-fish $r)
                "nu" => (ae-to-nu $r)
                _ => (error make { msg: $'no renderer for family ($shell). Add one in ae-render.' })
            }
        }
    )
    [ $head "" ($code | str join "\n\n") "" ] | str join (char nl)
}

def ae-check [shell: string, code: string] {
    let t = (ae-target $shell)
    let exe = (which $t.check.0 | get -o 0.path | default "")
    if $exe == "" { return { shell: $t.name, ok: null, error: "not installed" } }
    let tmp = ($nu.temp-dir | path join $"ae-check-($t.name)-($nu.pid).nu")
    $code | save --force $tmp
    let argv = (if $t.mode == "defs" { $t.check | append $'source "($tmp)"' } else { $t.check | append $tmp })
    let r = (^$argv.0 ...($argv | skip 1) | complete)
    rm --force $tmp
    { shell: $t.name, ok: ($r.exit_code == 0), error: ($r.stderr | str trim) }
}

# Validate, then print. Never prints code that the target shell rejects.
def ae-emit [shell: string, out?: path] {
    if $out != null {
        let written = (ae-write $shell $out)
        print $"wrote ($written) \((ae-render $shell | lines | length) lines)"
    } else {
        print -n (ae-render-checked $shell)
    }
}

# Where nushell reads its defs from. `ae sync` keeps this current.
def ae-nu-out [] {
    $env.AL_NU_OUT? | default ($nu.home-dir | path join ".cache" "ae" "aliases.nu")
}

def ae-render-checked [shell: string, only?: list] {
    let code = (ae-render $shell $only)
    let check = (ae-check $shell $code)
    if $check.ok == false {
        error make { msg: $"($check.shell) rejects this file, nothing written:\n($check.error)" }
    }
    $code
}

def ae-write [shell: string, out: path, only?: list] {
    let code = (ae-render-checked $shell $only)
    let full = ($out | path expand)
    let tmp = ($full + ".new")
    mkdir ($full | path dirname)
    $code | save --force $tmp
    mv --force $tmp $full
    $full
}

# Rewrite the file nushell sources. Mutations call it, so the next `source` is
# enough. Call it yourself after editing aliases.txt by hand.
def ae-sync [] {
    ae-write "nu" (ae-nu-out)
}

def ae-current-shell [] {
    # $SHELL is inherited and can lie, so ask the process that started us.
    let parent = (try { ^ps -o ppid= -p $nu.pid | str trim } catch { "" })
    let comm = (if $parent == "" { "" } else {
        try { ^ps -o comm= -p $parent | str trim } catch { "" }
    })
    let name = ($comm | path basename | str replace --regex '^-' '')
    if $name in ["nu" "bash" "zsh" "fish"] { return $name }
    let fromEnv = ($env.SHELL? | default "" | path basename)
    if $fromEnv in ["nu" "bash" "zsh" "fish"] { $fromEnv } else { "bash" }
}

# Textual expansion for `ae test`: what will this line become?
def ae-expand [line: string] {
    let words = ($line | split row ' ' | where {|w| $w != "" })
    if ($words | is-empty) { return "" }
    let r = (ae-parse | where name == ($words | first) | first)
    if ($r | is-empty) { return $line }
    let args = ($words | skip 1)
    let s = (ae-slots $r.body)
    mut out = $r.body
    for i in 0..<($s.count) {
        if $s.tail and $i == ($s.count - 1) {
            $out = ($out | str replace --all $'{($i)-}' ($args | skip $i | str join ' '))
        } else {
            $out = ($out | str replace --all $'{($i)}' ($args | get -o $i | default ''))
        }
    }
    if $s.count == 0 { $out = $'($out) ($args | str join " ")' }
    $out | str trim
}

def ae-problems [rows: list] {
    let dupes = ($rows | group-by name | transpose name aliases | where {|r| ($r.aliases | length) > 1 } | get name)
    $rows
    | each {|r|
        let nums = ($r.body | parse --regex '\{(?<n>\d+)(?<tail>-)?\}' | get n | into int | uniq | sort)
        mut notes = []
        if ($nums | is-not-empty) {
            let gaps = ((0..($nums | math max)) | where {|i| $i not-in $nums })
            if ($gaps | is-not-empty) { $notes = ($notes | append $'missing slot ($gaps | str join ", ")') }
            if ((ae-slots $r.body).tail and ($nums | last) != ($nums | math max)) {
                $notes = ($notes | append "tail slot is not last")
            }
        }
        if $r.name in $dupes { $notes = ($notes | append "duplicate name") }
        if ($notes | is-empty) { null } else { { name: $r.name, notes: ($notes | str join ", ") } }
    }
    | where {|p| $p != null }
}

# ─── commands ───

def main [] {
    main list
}

def "main version" [] { $VERSION }

def "main path" [] { ae-file | path expand }

def "main list" [
    pattern?: string
    --json (-j)
] {
    let rows = (ae-parse)
    let rows = (if $pattern == null { $rows } else {
        $rows | where {|r| ($r.name =~ $pattern) or ($r.doc =~ $pattern) or ($r.body =~ $pattern) }
    })
    if $json { $rows } else { $rows | select group name tag doc body }
}

def "main find" [pattern: string --json (-j)] {
    main list $pattern --json=$json
}

def "main info" [name: string] {
    let r = (ae-parse | where name == $name | first)
    if ($r | is-empty) { error make { msg: $'no alias ($name)' } }
    let s = (ae-slots $r.body)
    let params = if $s.count == 0 {
        " [words...]"
    } else {
        0..<$s.count | each {|i| if $s.tail and $i == ($s.count - 1) { " [words...]" } else { " <word>" } } | str join ""
    }
    let color = ($nu.is-interactive and ($env.config?.use_ansi_coloring? | default false))
    let head = if $color { $"(ansi green)($r.name)($params)(ansi reset)" } else { $"($r.name)($params)" }
    print $head
    if ($r.doc | is-not-empty) { print $"  ($r.doc)" }
    print $"  ($r.body)"
    print $"  shells: ($r.tag), group: ($r.group | if $in == '' { '-' } else { $in })"
}

# One line of another shell's alias listing, as {name, body}, or null.
#   alias gs='git status -sb'      bash, zsh
#   alias gs 'git status -sb'      fish
#   abbr -a gs 'git status -sb'    fish
#   alias gs = git status -sb      nushell
def ae-import-line [line: string] {
    let raw = ($line | str trim)
    # Only a declaration is a candidate, so prose and noise never become aliases.
    if not ($raw =~ '^(alias|abbr)\s') { return null }
    let t = ($raw
        | str replace --regex '^abbr\s+(-a|--add)\s+' ''
        | str replace --regex '^alias\s+' ''
        | str replace --regex '^abbr\s+' ''
    )
    if ($t | is-empty) { return null }
    let at = ($t | str index-of "=")
    let split = (if $at >= 0 {
        { name: ($t | str substring 0..<$at), body: ($t | str substring ($at + 1)..) }
    } else {
        let sp = ($t | str index-of " ")
        if $sp < 0 { return null }
        { name: ($t | str substring 0..<$sp), body: ($t | str substring ($sp + 1)..) }
    })
    let name = ($split.name | str trim)
    let body = (ae-unquote ($split.body | str trim))
    if ($name | is-empty) or ($body | is-empty) { return null }
    if ($name !~ '^[A-Za-z_][A-Za-z0-9_.-]*$') { return null }
    { name: $name, body: $body }
}

# Take one pair of quotes off a body.
def ae-unquote [s: string] {
    let n = ($s | str length)
    if $n < 2 { return $s }
    let first = ($s | str substring 0..<1)
    let last = ($s | str substring ($n - 1)..<$n)
    if ($first == $last) and ($first in ["'" '"']) {
        return ($s | str substring 1..<($n - 1))
    }
    $s
}

def "main add" [
    name: string
    ...body: string
] {
    let file = (ae-file)
    let text = ($body | str join ' ')
    if $text == "" { error make { msg: "usage: ae add NAME BODY..." } }
    if (ae-parse | where name == $name | is-not-empty) {
        error make { msg: $'($name) exists. `ae rm ($name)` first.' }
    }
    let before = (if ($file | path exists) { open --raw $file } else { "" })
    mkdir ($file | path dirname)
    $'($before | str trim)(char nl)($name) ($text)(char nl)' | save --force $file
    for shell in (ae-shells) {
        let check = (try { ae-check $shell (ae-render $shell) } catch { { ok: null, error: "render failed" } })
        if $check.ok == false {
            $before | save --force $file
            error make { msg: $"($name) breaks ($shell), so it was not saved:\n($check.error)" }
        }
    }
    ae-sync | ignore
    print $"added ($name). In nushell press alt+r, or `source (ae-nu-out)`."
}

def "main import" [
    shell?: string      # tag for the new aliases: sh (default), fish, or nu
    --from (-f): path   # a listing such as `bash -ic 'alias -p' > f`
    --dry               # print what would be added
] {
    if $from == null { error make { msg: "usage: ae import --from FILE [sh|fish|nu]" } }
    if not ($from | path exists) { error make { msg: $"no file ($from | path expand)" } }
    let tag = ($shell | default "sh")
    if $tag not-in (ae-targets | get family | append (ae-shells) | append "sh" | uniq) {
        error make { msg: $"unknown tag ($tag). Use one of (ae-shells | str join ', ')." }
    }
    let rows = (open --raw $from | lines | each {|l| ae-import-line $l } | where {|r| $r != null })
    let have = (ae-parse | get name)
    let fresh = ($rows | where {|r| $r.name not-in $have } | uniq-by name)
    if $dry { return ($fresh | each {|r| { name: $r.name, tag: $tag, body: $r.body } }) }
    if ($fresh | is-empty) { print "nothing to import"; return }
    let file = (ae-file)
    let before = (open --raw $file)
    let text = ($fresh | each {|r| $"($r.name) ($tag): ($r.body)" } | str join (char nl))
    $"($before | str trim)(char nl)($text)(char nl)" | save --force $file
    for s in (ae-shells) {
        let check = (try { ae-check $s (ae-render $s) } catch { { ok: null, error: "render failed" } })
        if $check.ok == false {
            $before | save --force $file
            error make { msg: $"import breaks ($s), so nothing was saved:\n($check.error)" }
        }
    }
    ae-sync | ignore
    let skipped = (($rows | length) - ($fresh | length))
    print $"imported ($fresh | length), skipped ($skipped) already present or unusable. In nushell press alt+r."
}

def "main rm" [name: string] {
    let file = (ae-file)
    let rows = (ae-parse | where name == $name)
    if ($rows | is-empty) { error make { msg: $'no alias ($name)' } }
    let target = ($rows.0.line)
    let lines = (open --raw $file | lines)
    let at = ($lines | enumerate | where {|x| ($x.item | str trim) == $target } | get 0.index)
    # Take the doc lines above it too, but stop at a section heading.
    mut top = $at
    while $top > 0 {
        let above = ($lines | get ($top - 1) | str trim)
        if ($above | str starts-with "#") and not ($above | str starts-with "##") {
            $top = $top - 1
        } else {
            break
        }
    }
    let kept = (($lines | first $top) | append ($lines | skip ($at + 1)) | str join (char nl))
    $"($kept)(char nl)" | save --force $file
    ae-sync | ignore
    print $"removed ($name). In nushell press alt+r, or `source (ae-nu-out)`."
}

def "main edit" [name?: string] {
    let file = (ae-file)
    let editor = ($env.VISUAL? | default ($env.EDITOR? | default "vi"))
    if $name == null {
        ^$editor $file
    } else {
        let r = (ae-parse | where name == $name | first)
        if ($r | is-empty) { error make { msg: $'no alias ($name)' } }
        let line = (
            open --raw $file | lines | enumerate
            | where {|x| ($x.item | str trim) == $r.line } | get 0.index | default 0
        ) + 1
        ^$editor $"($file):($line)"
    }
    # A hand edit is still an edit: refresh the file nushell sources, then check.
    ae-sync | ignore
    main check
}

def "main test" [...line: string] {
    let l = ($line | str join ' ')
    let out = (ae-expand $l)
    if $out == $l { return $'no alias in "($l)"' }
    let r = (ae-parse | where name == ($l | split row ' ' | first) | first)
    let s = (ae-slots $r.body)
    let extra = (($l | split row ' ' | where {|w| $w != "" } | length) - 1 - $s.count)
    if ($extra > 0) and (not $s.tail) {
        print --stderr $"note: ($extra) word\(s\) dropped. ($r.name) fills ($s.count) slot\(s\); use {($s.count)}- to take the rest."
    }
    $out
}

def "main sync" [] {
    ae-sync | ignore
    print ("synced " + (ae-nu-out | path expand))
}

def "main check" [...names: string --json (-j)] {
    let all = (ae-parse)
    let missing = ($names | where {|n| $n not-in ($all | get name) })
    if ($missing | is-not-empty) { error make { msg: $"no alias ($missing | str join ', ')" } }
    let rows = (if ($names | is-empty) { $all } else { $all | where {|r| $r.name in $names } })
    let problems = (ae-problems $rows)
    # bash covers zsh, so report one row per real output target.
    # One row per output family: bash covers zsh.
    let targets = (ae-targets | where {|t| $t.name == $t.family } | get name)
    let shells = (
        $targets | each {|s|
            let code = (try { ae-render $s $rows } catch {|e| "error: " + $e.msg })
            if ($code | str starts-with "error: ") {
                { shell: $s, ok: false, error: $code }
            } else {
                ae-check $s $code
            }
        }
    )
    if $json { { problems: $problems, shells: $shells } } else {
        let scope = if ($names | is-empty) { "all aliases" } else { $names | str join " " }
        print ("checking " + $scope + " (" + ($rows | length | into string) + " of " + ($all | length | into string) + ")")
        for r in $shells {
            let state = if $r.ok == null { "skip" } else if $r.ok { "ok" } else { "FAIL" }
            let label = if $r.shell == "bash" { "bash+zsh" } else { $r.shell }
            print $"  ($label | fill -a left -w 9) ($state)  ($r.error | str replace --all (char nl) ' ' | str trim)"
        }
        if ($problems | is-not-empty) { print "aliases:"; $problems }
        # A checker must fail loudly: scripts read the exit code.
        let failed = ($shells | where {|r| $r.ok == false } | length) + ($problems | length)
        if $failed > 0 { exit 1 }
    }
}

def "main doc" [] {
    let rows = (ae-parse)
    let groups = ($rows | group-by group --to-table)
    $groups | each {|g|
        let head = if $g.group == "" { "ungrouped" } else { $g.group }
        [ $"## ($head)"
          ($g.items | each {|r|
              let usage = if (ae-slots $r.body).count == 0 { $r.name } else {
                  $r.body | str replace --regex '\{\d+-?\}' '<word>'
              }
              let tag = if $r.tag == "all" { "" } else { $" \(($r.tag)\)" }
              $"- `($usage)` — ($r.doc)($tag)"
          } | str join "\n")
        ] | str join "\n"
    } | str join "\n\n"
}

def "main init" [
    what?: string      # a shell name, or a FILE to write nushell defs to
    --list
] {
    if $list { print (ae-shells | str join (char nl)); return }
    # `ae init bash` names a shell; `ae init ~/.cache/ae/aliases.nu` names a file.
    if ($what != null) and ($what not-in (ae-shells)) {
        let written = (ae-write "nu" $what)
        print $"wrote ($written) \((ae-render "nu" | lines | length) lines)"
        return
    }
    let s = ($what | default (ae-current-shell))
    ae-emit $s
}

def "main complete" [shell?: string] {
    let s = ($shell | default (ae-current-shell))
    let t = (ae-target $s)
    let subs = [list set find info add import rm edit test doc sync check init complete path version]
    let all = ($subs | append (ae-parse | get name))
    let words = ($all | str join " ")
    if $t.family == "nu" {
        return ($all | each {|n| { value: $n } } | to nuon)
    }
    if $t.family == "fish" {
        return ($all | each {|n| $'complete -c ae -a "($n)"' } | str join (char nl))
    }
    if $t.name == "zsh" {
        return ("#compdef ae" + (char nl) + "_arguments '1:name:(" + $words + ")'")
    }
    $'complete -W "($words)" ae'
}

# The grouping system: `## heading` in the data file, shown with its aliases.
def "main set" [group?: string] {
    let rows = (ae-parse)
    let known = ($rows | get group | uniq)
    if $group == null {
        print "Groups come from `## heading` lines in the data file:"
        print ""
        print "  ## git"
        print "  # status, short"
        print "  gs    git status -sb"
        print ""
        print "The heading opens a group, the `#` line documents the alias below it."
        print "`ae list` and `ae doc` keep the groups in file order."
        print ""
        print "groups:"
        $known | each {|g|
            let n = ($rows | where group == $g | length)
            print $"  ($g | if $in == '' { 'ungrouped' } else { $in } | fill -a left -w 12) ($n)"
        } | ignore
        null
    } else if $group in $known {
        $rows | where group == $group | select name tag doc body
    } else {
        error make { msg: $"no group ($group). Have: ($known | str join ', ')" }
    }
}