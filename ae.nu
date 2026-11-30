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
const SHELLS = ["nu" "bash" "zsh" "fish"]

def ae-file [] {
    $env.AL_FILE? | default (
        ($env.XDG_CONFIG_HOME? | default ($nu.home-dir | path join ".config"))
        | path join "ae" "aliases.txt"
    )
}

# A tag decides which shells get an alias. No tag means every shell.
def ae-tag [body: string] {
    let m = ($body | parse --regex '^(?<tag>nu|sh|bash|zsh|fish):\s*(?<rest>.*)$' | first)
    if ($m | is-empty) { { tag: "all", body: ($body | str trim) } } else {
        let tag = (match $m.tag { "bash" => "sh", "zsh" => "sh", _ => $m.tag })
        { tag: $tag, body: ($m.rest | str trim) }
    }
}

def ae-tagged [a: record, shell: string] {
    let s = (match $shell { "zsh" => "sh", _ => $shell })
    $a.tag == "all" or $a.tag == $s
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
    let shell = (match $shell { "zsh" => "bash", "sh" => "bash", _ => $shell })
    let rows = (if $only == null { ae-parse } else { $only } | where {|r| ae-tagged $r $shell })
    let head = $'# ae ($VERSION): generated from (ae-file). Do not edit.'
    let code = (
        $rows | each {|r|
            match $shell {
                "bash" => (ae-to-sh $r)
                "fish" => (ae-to-fish $r)
                "nu" => (ae-to-nu $r)
                _ => (error make { msg: $'unknown shell ($shell). Use one of ($SHELLS | str join ", ").' })
            }
        }
    )
    [ $head "" ($code | str join "\n\n") "" ] | str join (char nl)
}

def ae-check [shell: string, code: string] {
    let shell = (match $shell { "zsh" => "bash", "sh" => "bash", _ => $shell })
    let exe = (which $shell | get -o 0.path | default "")
    if $exe == "" { return { shell: $shell, ok: null, error: "not installed" } }
    let tmp = ($nu.temp-dir | path join $"ae-check-($shell)-($nu.pid).nu")
    $code | save --force $tmp

    # An unknown shell never reaches here: callers pass $SHELLS.
    let r = (
        match $shell {
            "nu" => (^nu --no-config-file -c $'source "($tmp)"' | complete)
            "bash" => (^bash --noprofile --norc -n $tmp | complete)
            "fish" => (^fish -n $tmp | complete)
            _ => (error make { msg: $'unknown shell ($shell)' })
        }
    )
    rm --force $tmp
    { shell: $shell, ok: ($r.exit_code == 0), error: ($r.stderr | str trim) }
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
    for shell in $SHELLS {
        let check = (try { ae-check $shell (ae-render $shell) } catch { { ok: null, error: "render failed" } })
        if $check.ok == false {
            $before | save --force $file
            error make { msg: $"($name) breaks ($shell), so it was not saved:\n($check.error)" }
        }
    }
    ae-sync | ignore
    print $"added ($name). In nushell press alt+r, or `source (ae-nu-out)`."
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
    let targets = ["nu" "bash" "fish"]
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
    if $list { print ($SHELLS | str join (char nl)); return }
    # `ae init bash` names a shell; `ae init ~/.cache/ae/aliases.nu` names a file.
    if ($what != null) and ($what not-in $SHELLS) {
        let written = (ae-write "nu" $what)
        print $"wrote ($written) \((ae-render "nu" | lines | length) lines)"
        return
    }
    let s = ($what | default (ae-current-shell))
    ae-emit $s
}

def "main complete" [shell?: string] {
    let s = ($shell | default (ae-current-shell))
    let subs = [list set find info add rm edit test doc sync check init complete path version]
    let words = (($subs | append (ae-parse | get name)) | str join " ")
    match $s {
        "bash" => $'complete -W "($words)" ae'
        "zsh" => ("#compdef ae" + (char nl) + "_arguments '1:name:(" + $words + ")'")
        "fish" => (($subs | append (ae-parse | get name)) | each {|n| $'complete -c ae -a "($n)"' } | str join (char nl))
        "nu" => (($subs | append (ae-parse | get name)) | each {|n| { value: $n } } | to nuon)
        _ => (error make { msg: $'unknown shell ($s)' })
    }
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
