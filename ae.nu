#!/usr/bin/env -S nu --no-config-file

# ae — aliases interop for bash, zsh, fish, and nushell.
#
# `ae help` lists the commands. `ae help COMMAND` shows the flags of one.
#
# Data: $AL_FILE, else ~/.config/ae/aliases.txt
# Builds: aliases.bash, aliases.fish, and aliases.nu beside the store.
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
        let r = (ae-write $shell $out)
        print $"($r.state) ($r.path) \((ae-render $shell | lines | length) lines)"
    } else {
        print -n (ae-render-checked $shell)
    }
}

# Builds sit beside the store, in the XDG config directory.
def ae-build-dir [] {
    let dir = ($env.AL_DIR? | default (ae-file | path dirname))
    $dir | path expand
}

# A path with its parent resolved, so /tmp and /private/tmp compare equal.
# The file itself may not exist yet, so expand the directory, then join the name.
def ae-real-path [p: path] {
    let dir = ($p | path dirname)
    if ($dir | path exists) { ($dir | path expand) | path join ($p | path basename) } else { $p | path expand }
}

# The build file for one family: aliases.bash, aliases.fish, aliases.nu.
def ae-build-path [family: string] {
    if $family == "nu" {
        let alt = ($env.AL_NU_OUT? | default "")
        if $alt != "" { return (ae-real-path $alt) }
    }
    ae-real-path (ae-build-dir | path join $"aliases.($family)")
}

def ae-nu-out [] { ae-build-path "nu" }

def ae-render-checked [shell: string, only?: list] {
    let code = (ae-render $shell $only)
    let check = (ae-check $shell $code)
    if $check.ok == false {
        error make { msg: $"($check.shell) rejects this file, nothing written:\n($check.error)" }
    }
    $code
}

# Write one build after its check. An unchanged build is not rewritten.
def ae-write [shell: string, out: path, only?: list] {
    let code = (ae-render-checked $shell $only)
    let full = ($out | path expand)
    let before = (if ($full | path exists) { open --raw $full } else { "" })
    if $before == $code { return { family: $shell, state: "same", path: $full } }
    let tmp = ($full + ".new")
    mkdir ($full | path dirname)
    $code | save --force $tmp
    mv --force $tmp $full
    { family: $shell, state: "wrote", path: $full }
}

# Every family once, after checks. Used by install and by the chezmoi script.
def ae-build-all [] {
    ae-targets | get family | uniq | each {|f| ae-write $f (ae-build-path $f) }
}

# Rewrite the build nushell sources. Mutations call it, so the next `source` is
# enough. Call it yourself after editing aliases.txt by hand.
def ae-sync [] {
    ae-write "nu" (ae-nu-out) | ignore
}

# Chezmoi carries the store, ae renders it. The run script below rebuilds
# after an apply, and only when the store changed.

def ae-chezmoi-name [] { "run_onchange_after_ae.sh.tmpl" }

# Where the store sits in the source tree, or "" when chezmoi does not carry it.
def ae-chezmoi-store-src [] {
    let src = (ae-chezmoi-source)
    if $src == "" { return "" }
    # An override source has no chezmoi state to ask, so assume the default name.
    if ($env.AL_CHEZMOI_SOURCE? | default "") != "" {
        return (["dot_config" "ae" "aliases.txt"] | path join)
    }
    let r = (^chezmoi source-path (ae-file | path expand) | complete)
    if $r.exit_code != 0 { return "" }
    let p = ($r.stdout | str trim)
    if $p == "" { return "" }
    try { $p | path relative-to $src } catch { "" }
}

# The hash line makes chezmoi rerun the script only when the store changes.
def ae-chezmoi-script [rel: string] {
    let hash = (if $rel == "" { '{{ "store is not managed" }}' } else { $'{{ include "($rel)" | sha256sum }}' })
    [
        "#!/bin/sh"
        "# Installed by `ae chezmoi add`. Chezmoi runs it when the store changes."
        $"# aliases hash: ($hash)"
        "# Rebuilds every shell build, and fails when a shell rejects one."
        "command -v ae >/dev/null 2>&1 || exit 0"
        "exec ae build"
    ] | str join (char nl)
}

# The source directory, or "" when chezmoi is absent. AL_CHEZMOI_SOURCE names
# another source directory, which keeps the tests off the real one.
def ae-chezmoi-source [] {
    let alt = ($env.AL_CHEZMOI_SOURCE? | default "")
    if $alt != "" { return ($alt | path expand) }
    if (which chezmoi | is-empty) { return "" }
    let r = (^chezmoi source-path | complete)
    if $r.exit_code != 0 { return "" }
    $r.stdout | str trim
}

# "managed", "not managed", or "" when only a real chezmoi home can answer.
def ae-chezmoi-managed [] {
    if ($env.AL_CHEZMOI_SOURCE? | default "") != "" { return "" }
    if (which chezmoi | is-empty) { return "" }
    let home = ($nu.home-dir | path expand)
    let rel = (try { ae-file | path expand | path relative-to $home } catch { "" })
    if $rel == "" { return "" }
    let r = (^chezmoi managed | complete)
    if $r.exit_code != 0 { return "" }
    if ($r.stdout | lines | any {|l| ($l | str trim) == $rel }) { "managed" } else { "not managed" }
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
        let hits = ($r.body | parse --regex '\{(?<n>\d+)(?<tail>-)?\}' | each {|h| { n: ($h.n | into int), tail: ($h.tail == "-") } })
        let nums = ($hits | get n | uniq | sort)
        mut notes = []
        if ($nums | is-not-empty) {
            let gaps = ((0..($nums | math max)) | where {|i| $i not-in $nums })
            if ($gaps | is-not-empty) { $notes = ($notes | append $'missing slot ($gaps | str join ", ")') }
            let tail = ($hits | where tail | get -o 0.n)
            if ($tail != null) and ($tail != ($nums | last)) {
                $notes = ($notes | append "a slot comes after the tail slot")
            }
        }
        if $r.name in $dupes { $notes = ($notes | append "duplicate name") }
        if ($notes | is-empty) { null } else { { name: $r.name, notes: ($notes | str join ", ") } }
    }
    | where {|p| $p != null }
}


def main [...args: string] {
    let words = ($args | where {|w| $w != "" })
    # An empty store is a first run: the tool explains itself instead.
    if not ((ae-file | path exists) and ((ae-parse | is-not-empty))) {
        main help
        return
    }
    # A word that is not a command is a search: `ae fil` is `ae find fil`.
    if ($words | is-empty) {
        return (main find)
    }
    let pattern = ($words | str join " ")
    let rows = (main find $pattern)
    if ($rows | is-empty) {
        print --stderr $"no alias matches ($pattern). Try: ae help"
        exit 2
    }
    $rows
}

# Every subcommand in one table. `ae help`, the completions, and the tests
# read it, so the tool documents itself and cannot drift.
#   group  core: one row with its usage; shells, store: a name only
def ae-commands [] {
    [
        { name: "add", usage: "NAME BODY...", group: "core", help: "add, checked before it is saved" }
        { name: "rm", usage: "NAME", group: "core", help: "remove" }
        { name: "edit", usage: "", group: "core", help: "open the store in your editor" }
        { name: "find", usage: "[PATTERN]", group: "core", help: "list aliases, or search names, docs, and bodies" }
        { name: "pick", usage: "[PATTERN]", group: "core", help: "choose one alias" }
        { name: "info", usage: "NAME", group: "core", help: "one alias in full" }
        { name: "import", usage: "FILE...", group: "core", help: "read another shell's file" }
        { name: "test", usage: "LINE...", group: "core", help: "show what a line expands to" }
        { name: "help", usage: "[COMMAND]", group: "core", help: "this list, or one command" }
        { name: "build", usage: "", group: "shells", help: "write the build for each shell" }
        { name: "install", usage: "", group: "shells", help: "hook the shells you pick" }
        { name: "check", usage: "", group: "shells", help: "validate in every shell" }
        { name: "doctor", usage: "", group: "shells", help: "check the setup" }
        { name: "init", usage: "", group: "shells", help: "print shell code" }
        { name: "sync", usage: "", group: "shells", help: "rebuild the nushell build" }
        { name: "doc", usage: "", group: "store", help: "markdown overview" }
        { name: "set", usage: "", group: "store", help: "groups" }
        { name: "path", usage: "", group: "store", help: "print the store path" }
        { name: "export", usage: "[FILE]", group: "store", help: "write the store as JSON" }
        { name: "chezmoi", usage: "", group: "store", help: "chezmoi run script" }
        { name: "complete", usage: "", group: "store", help: "completion spec" }
        { name: "version", usage: "", group: "store", help: "print the version" }
    ]
}

# The command list, from the one table above.
def "main help" [command?: string] {
    let known = (ae-commands | get name)
    if $command != null {
        if $command not-in $known {
            print --stderr $"no command ($command). Try: ae help"
            exit 2
        }
        print (help main $command | to text | str trim)
        return
    }
    print $"ae ($VERSION) — aliases in one plain-text file, for bash, zsh, fish, and nushell.\n"
    for c in (ae-commands | where group == "core") {
        let left = ([$c.name $c.usage] | where {|x| $x != "" } | str join " ")
        print $"  ae ($left | fill -a left -w 24) ($c.help)"
    }
    print ""
    for g in ["shells" "store"] {
        let names = (ae-commands | where group == $g | get name | str join "  ")
        print $"  ($g | fill -a left -w 8) ($names)"
    }
    print ""
    print $"  (ae-file)  the store"
    print $"  (ae-build-dir)  the builds"
    print "  ae help COMMAND, or ae COMMAND --help, for the flags of one"
    print "  ae WORD searches, when WORD is not a command"
}

def "main version" [] { $VERSION }

def "main path" [] { ae-file | path expand }

# A pattern is a regex when it compiles, and plain text when it does not, so a
# stray bracket still searches instead of stopping with a parser error.
def ae-matcher [pattern: string] {
    let ok = (try { ("" =~ $pattern); true } catch { false })
    if $ok { {|s| $s =~ $pattern } } else { {|s| $s | str contains $pattern } }
}

# List every alias, grouped, in file order; a pattern narrows it.
def "main find" [
    pattern?: string
    --json (-j)
] {
    let rows = (ae-parse)
    let rows = (if $pattern == null { $rows } else {
        let hit = (ae-matcher $pattern)
        $rows | where {|r| (do $hit $r.name) or (do $hit $r.doc) or (do $hit $r.body) }
    })
    if $json { $rows } else { $rows | select group name tag doc body }
}

# Store lines for records, in the syntax ae-parse reads back.
# A group heading, then a doc line, then the alias. `all` writes no tag.
def ae-record-lines [rows: list] {
    mut lines = []
    mut group = ""
    for r in $rows {
        if $r.group != $group {
            # A bare heading returns to ungrouped rows.
            $lines = ($lines | append (if ($r.group | is-empty) { "##" } else { $'## ($r.group)' }))
            $group = $r.group
        }
        if ($r.doc | is-not-empty) {
            $lines = ($lines | append $'# ($r.doc)')
        }
        let tag = (if $r.tag == "all" or ($r.tag | is-empty) { "" } else { $"($r.tag): " })
        $lines = ($lines | append $"($r.name) ($tag)($r.body)")
    }
    $lines
}

# The store text with lines appended: one newline between, none at the front.
def ae-append [before: string, text: string] {
    let b = ($before | str trim)
    let t = ($text | str trim)
    (if $b == "" { $t } else { $b + (char nl) + $t }) + (char nl)
}

# The rows of a JSON export, with defaults filled in.
# Bad JSON exits 2 before any write, so the store stays as it was.
def ae-json-rows [file: path] {
    let text = (try { open --raw $file } catch { "" })
    let rows = (try { $text | from json } catch { null })
    if $rows == null or (($rows | describe) !~ '^(list|table)') {
        print --stderr $"($file | path expand) is not a JSON alias list"
        exit 2
    }
    if ($rows | where {|r| ($r | describe) !~ '^(record|table)' } | is-not-empty) {
        print --stderr $"($file | path expand) has a row that is not a record"
        exit 2
    }
    let named = ($rows | where {|r| ((($r | get -o name) | default "" | into string) =~ '^[A-Za-z_][A-Za-z0-9_.-]*$') })
    if ($named | length) != ($rows | length) {
        print --stderr $"($file | path expand) has a row with no usable name"
        exit 2
    }
    $rows | each {|r|
        {
            name: ($r | get -o name | into string)
            body: ($r | get -o body | default "" | into string)
            tag: ($r | get -o tag | default "all" | into string)
            doc: ($r | get -o doc | default "" | into string)
            group: ($r | get -o group | default "" | into string)
        }
    }
}

# Every record as JSON: group, name, tag, doc, body, in file order.
def "main export" [file?: path] {
    let rows = (ae-parse | select group name tag doc body)
    let text = ($rows | to json)
    if $file == null {
        print $text
        return
    }
    let out = ($file | path expand)
    mkdir ($out | path dirname)
    $"($text)(char nl)" | save --force $out
    let n = ($rows | length)
    print ("wrote " + $out + " (" + ($n | into string) + " records)")
}
# Choose one alias and print its name, to insert at the prompt.
def "main pick" [pattern?: string] {
    let rows = (if $pattern == null { ae-parse } else {
        let hit = (ae-matcher $pattern)
        ae-parse | where {|r| (do $hit $r.name) or (do $hit $r.doc) or (do $hit $r.body) }
    })
    if ($rows | is-empty) {
        print --stderr $"no alias in ($pattern)"
        exit 2
    }
    # A pipe gets name and body, one row per line.
    if not (is-terminal --stdin) {
        print ($rows | each {|r| $"($r.name)\t($r.body)" } | str join (char nl))
        return
    }
    # No fzf: show the rows, so a name is still there to copy.
    if (which fzf | is-empty) {
        print ($rows | each {|r| $"($r.name)\t($r.body)" } | str join (char nl))
        print --stderr "no fzf. Rows above. Use ae find WORD to narrow."
        return
    }
    let r = (
        $rows | each {|a| $"($a.name)\t($a.doc)\t($a.body)" }
        | str join (char nl)
        | ^fzf --with-nth 1,2 | complete
    )
    let name = (
        if ($r.exit_code == 0) and ($r.stdout | is-not-empty) {
            $r.stdout | lines | first | split row (char tab) | first
        } else { null }
    )
    if ($name | is-empty) {
        print --stderr "nothing picked"
        exit 2
    }
    print $name
}

# Show one alias in full.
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

# One declaration from another system, as {name, body, tag}, or null.
#   alias gs='git status -sb'      bash, zsh     sh
#   abbr -a gs 'git status -sb'    fish          fish
#   alias gs 'git status -sb'      fish          fish
#   alias gs = git status -sb      nushell       nu
#   def gs [] { git status -sb }   nushell       nu
# A nushell def with parameters, a zsh global alias, or a nushell body that
# reads $variables is skipped: ae cannot carry it to the other shells.
def ae-import-line [line: string] {
    let raw = ($line | str trim)
    # Only a declaration is a candidate, so prose and noise never become aliases.
    if ($raw | is-empty) or ($raw | str starts-with "#") { return null }
    # A zsh global or suffix alias is not a command, so it cannot be a function.
    if ($raw =~ '^(export\s+)?alias\s+(-g|-s|--global)\s') { return null }
    # A pattern or function abbreviation has no body that ae can carry.
    if ($raw =~ '^abbr\b.*(--regex|--function|--command)') { return null }
    let kind = (
        if ($raw =~ '^(export\s+)?alias\s') { "alias" }
        else if ($raw =~ '^abbr\s') { "abbr" }
        else if ($raw =~ '^(export\s+)?def\s') { "def" }
        else { return null }
    )
    if $kind == "def" { return (ae-import-def $raw) }
    let tag = (if $kind == "abbr" { "fish" } else { "" })
    let t = ($raw
        | str replace --regex '^(export\s+)?alias\s+(-g\s+)?' ''
        | str replace --regex '^abbr\s+(-a|--add)\s+' ''
        | str replace --regex '^abbr\s+' ''
        | str replace --regex '^--\s+' ''
    )
    if ($t | is-empty) { return null }
    let sp = ($t | str index-of " ")
    let spaced = ($t | str index-of " = ")
    let tight = ($t | str index-of "=")
    # A nushell alias spaces its equals sign out; a shell alias does not.
    let form = (
        if ($spaced >= 0) and ($spaced == $sp) { "nu" }
        else if ($tight >= 0) and (($sp < 0) or ($tight < $sp)) { "shell" }
        else { "words" }
    )
    let split = (
        match $form {
            "nu" => { name: ($t | str substring 0..<$spaced), body: ($t | str substring ($spaced + 3)..) }
            "shell" => { name: ($t | str substring 0..<$tight), body: ($t | str substring ($tight + 1)..) }
            _ => {
                if $sp < 0 { return null }
                { name: ($t | str substring 0..<$sp), body: ($t | str substring ($sp + 1)..) }
            }
        }
    )
    let name = ($split.name | str trim)
    let body = (ae-unquote ($split.body | str trim) | str trim)
    if ($name | is-empty) or ($body | is-empty) { return null }
    if ($name !~ '^[A-Za-z_][A-Za-z0-9_.-]*$') { return null }
    let tag = (
        match $form {
            "nu" => "nu"
            "shell" => (if $tag == "" { "sh" } else { $tag })
            _ => "fish"
        }
    )
    { name: $name, body: $body, tag: $tag }
}

# `def NAME [] { BODY }` from nushell. Parameters and $variables cannot cross.
def ae-import-def [raw: string] {
    let t = ($raw | str replace --regex '^(export\s+)?def\s+(--\w+\s+)*' '')
    let sp = ($t | str index-of " ")
    if $sp < 0 { return null }
    let name = ($t | str substring 0..<$sp)
    let rest = ($t | str substring ($sp + 1).. | str trim)
    let open = ($rest | str index-of "{")
    if $open < 0 { return null }
    let sig = ($rest | str substring 0..<$open)
    if ($sig | str replace --all "[" "" | str replace --all "]" "" | str trim) != "" { return null }
    let inner = ($rest | str substring ($open + 1).. | str trim)
    # `def f [] { body }` closes with the brace that opened it, so drop one only.
    if not ($inner | str ends-with "}") { return null }
    let body = ($inner | str substring 0..<(($inner | str length) - 1) | str trim)
    if ($body | is-empty) or ($body | str contains "$") { return null }
    if ($name !~ '^[A-Za-z_][A-Za-z0-9_.-]*$') { return null }
    { name: $name, body: $body, tag: "nu" }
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

# Append one alias, after every shell accepts it.
def "main add" [
    name: string
    ...body: string
] {
    let file = (ae-file)
    let text = ($body | str join ' ')
    if $text == "" {
        print --stderr "usage: ae add NAME BODY..."
        exit 2
    }
    # The store keeps one record per line: name, space, body.
    # A name outside that shape cannot read back. Refuse it here.
    if ($name !~ '^[A-Za-z_][A-Za-z0-9_.-]*$') {
        print --stderr $'($name) is not a name. Letters, digits, dot, dash, underscore only.'
        exit 2
    }
    if (ae-parse | where name == $name | is-not-empty) {
        error make { msg: $'($name) exists. `ae rm ($name)` first.' }
    }
    let want = (ae-tag $text)
    # A body that opens with its own name would call itself.
    if (($want.body | split row ' ' | first) == $name) {
        print --stderr $'($name) calls itself. It would loop.'
        exit 2
    }
    # A bare hash starts a comment. It would drop the rest.
    if ($want.body =~ '(^|\s)#') {
        print --stderr $'($name) has a bare hash. It would comment out the rest.'
        exit 2
    }
    # Many aliases shadow a real command on purpose. Warn only.
    let hit = (try { which $name | get -o 0 } catch { null })
    if ($hit | is-not-empty) {
        print --stderr $'warning: ($name) is on PATH too.'
    }
    let before = (if ($file | path exists) { open --raw $file } else { "" })
    mkdir ($file | path dirname)
    ae-append $before $"($name) ($text)" | save --force $file
    # Read the store back. The body must match the typed body.
    let back = (ae-parse | where name == $name | get -o 0)
    if ($back | is-empty) or ($back.body != $want.body) or ($back.tag != $want.tag) {
        $before | save --force $file
        let got = (if ($back | is-empty) { "no record" } else { $back.body })
        print --stderr $'($name) does not read back. Nothing saved.'
        print --stderr $'typed: ($text)'
        print --stderr $'store: ($got)'
        exit 2
    }
    for shell in (ae-shells) {
        let check = (try { ae-check $shell (ae-render $shell) } catch { { ok: null, error: "render failed" } })
        if $check.ok == false {
            $before | save --force $file
            error make { msg: $"($name) breaks ($shell), so it was not saved:\n($check.error)" }
        }
    }
    ae-build-all | ignore
    print $"added ($name)"
}

# Read declarations from other shells' files, or a JSON export.
def "main import" [
    ...files: path       # rc files or listings, such as ~/.zshrc
    --tag: string        # tag every row with this shell: sh, fish, or nu
    --dry                # print what would be added
    --json (-j)          # read the JSON that `ae export` writes
] {
    if $json and (($files | length) != 1) {
        print --stderr "usage: ae import --json FILE"
        exit 2
    }
    if ($files | is-empty) {
        print --stderr "usage: ae import FILE... [--tag sh|fish|nu] [--dry]"
        exit 2
    }
    for f in $files {
        if not ($f | path exists) { error make { msg: $"no file ($f | path expand)" } }
    }
    if $tag != null and $tag not-in (ae-targets | get family | append (ae-shells) | append "sh" | uniq) {
        error make { msg: $"unknown tag ($tag). Use one of (ae-shells | str join ', ')." }
    }
    # Each line keeps the tag of the shell it came from, unless one is given.
    let rows = (
        if $json {
            ae-json-rows ($files | first)
        } else {
            $files | each {|f|
                open --raw $f | lines | each {|l| ae-import-line $l } | where {|r| $r != null }
                | each {|r| if $tag == null { $r } else { { name: $r.name, body: $r.body, tag: $tag } } }
            } | flatten
        }
    )
    let have = (ae-parse | get name)
    let fresh = ($rows | where {|r| $r.name not-in $have } | uniq-by name)
    if $dry { return ($fresh | each {|r| { name: $r.name, tag: $r.tag, body: $r.body } }) }
    if ($fresh | is-empty) { print "nothing to import"; return }
    let file = (ae-file)
    let before = (if ($file | path exists) { open --raw $file } else { "" })
    # A JSON import keeps group and doc lines, so the round trip is lossless.
    let text = (
        if $json {
            ae-record-lines $fresh | str join (char nl)
        } else {
            $fresh | each {|r| $"($r.name) ($r.tag): ($r.body)" } | str join (char nl)
        }
    )
    if $json { mkdir ($file | path dirname) }
    ae-append $before $text | save --force $file
    for s in (ae-shells) {
        let check = (try { ae-check $s (ae-render $s) } catch { { ok: null, error: "render failed" } })
        if $check.ok == false {
            $before | save --force $file
            error make { msg: $"import breaks ($s), so nothing was saved:\n($check.error)" }
        }
    }
    ae-build-all | ignore
    let skipped = (($rows | length) - ($fresh | length))
    print $"imported ($fresh | length), skipped ($skipped)"
}

# Remove one alias and its doc lines.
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
    ae-build-all | ignore
    print $"removed ($name)"
}

# Open the store in the default editor.
#   VISUAL, then EDITOR, then the platform default. An editor with flags works.
def "main edit" [...extra: string] {
    if not ($extra | is-empty) {
        print --stderr $"edit takes no words. Try: ae info ($extra | first)"
        exit 2
    }
    let file = (ae-file)
    let editor = (
        $env.VISUAL? | default ($env.EDITOR? | default (if $nu.os-info.name == "macos" { "open -t" } else { "vi" }))
    )
    let words = ($editor | split row ' ' | where {|w| $w != "" })
    ^($words | first) ...($words | skip 1) $file
    # A hand edit is still an edit: refresh the file nushell sources, then check.
    ae-build-all | ignore
    main check
}

# Show what a line becomes, without running it.
def "main test" [...line: string] {
    let l = ($line | str join ' ')
    let out = (ae-expand $l)
    if $out == $l { return $'no alias in "($l)"' }
    let r = (ae-parse | where name == ($l | split row ' ' | first) | first)
    let s = (ae-slots $r.body)
    let extra = (($l | split row ' ' | where {|w| $w != "" } | length) - 1 - $s.count)
    if ($extra > 0) and (not $s.tail) {
        print --stderr $"note: ($extra) word\(s\) dropped. ($r.name) fills ($s.count) slot\(s\); use {($s.count - 1)}- to take the rest."
    }
    $out
}

# Write the build for each family, after the shell accepts it.
#   ae build           every family
#   ae build bash nu   only the families of those shells
def "main build" [...shells: string --dry (-n)] {
    let bad = ($shells | where {|s| $s not-in (ae-shells) })
    if ($bad | is-not-empty) {
        print --stderr $"unknown shell ($bad | str join ', '). Use (ae-shells | str join ', ')."
        exit 2
    }
    let families = (
        if ($shells | is-empty) { ae-targets | get family | uniq }
        else { $shells | each {|s| ae-target $s | get family } | uniq }
    )
    for f in $families {
        let out = (ae-build-path $f)
        if $dry {
            print $"  dry   ($out)"
            continue
        }
        let r = (ae-write $f $out)
        print $"  ($r.state | fill -a left -w 5) ($r.path)"
    }
}

# Rebuild the nushell build alone.
def "main sync" [] {
    ae-sync
    print $"synced (ae-nu-out | path expand), alt+r reloads nushell"
}

# Validate the store in every shell.
def "main check" [...names: string --json (-j)] {
    let all = (ae-parse)
    let missing = ($names | where {|n| $n not-in ($all | get name) })
    if ($missing | is-not-empty) { error make { msg: $"no alias ($missing | str join ', ')" } }
    let rows = (if ($names | is-empty) { $all } else { $all | where {|r| $r.name in $names } })
    let problems = (ae-problems $rows)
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
        if ($problems | is-not-empty) {
            print "aliases:"
            print ($problems | each {|p| $"  ($p.name | fill -a left -w 12) ($p.notes)" } | str join (char nl))
        }
        # A checker must fail loudly: scripts read the exit code.
        let failed = ($shells | where {|r| $r.ok == false } | length) + ($problems | length)
        if $failed > 0 { exit 1 }
    }
}
# Read a startup file. An absent file reads as empty text.
def ae-rc-text [rc: path] {
    if ($rc | path exists) { open --raw $rc } else { "" }
}

# A build is stale when the store is newer. A missing file is not stale.
def ae-stale [build: path, store: path] {
    if not (($build | path exists) and ($store | path exists)) { return false }
    (ls $build | get 0.modified) < (ls $store | get 0.modified)
}

# Shorten a path under home to ~, for the report.
def ae-tilde [p: path] {
    $p | str replace $'($nu.home-dir | path expand)/' "~/"
}

# One shell: build present, build fresh, build accepted, then the marker line.
def ae-doctor-shell [hook: record, store: path] {
    let build = (ae-build-path (ae-tag-family $hook.shell))
    if (which $hook.shell | is-empty) {
        return { shell: $hook.shell, rc: $hook.rc, state: "skip", note: "not installed" }
    }
    let build_ok = ($build | path exists)
    let verdict = (if $build_ok { ae-check $hook.shell (open --raw $build) } else { { ok: true } })
    let lines = (ae-rc-text $hook.rc | lines)
    let at = ($lines | enumerate | where {|l| $l.item | str starts-with "# ae: aliases from" } | get -o 0.index)
    # The line under the marker must be the one this ae writes, in either mode.
    let installed = (if $at == null { "" } else { $lines | get -o ($at + 1) | default "" })
    let known = (["source" "eval"] | each {|m| ae-hooks $m | where shell == $hook.shell | get -o 0.line | default "" })
    let note = (
        if not $build_ok { "missing build" }
        else if (ae-stale $build $store) { "stale build" }
        else if ($verdict.ok == false) { "build rejected" }
        else if $at == null { "no marker" }
        else if ($installed not-in $known) { "hook is out of date (ae install)" }
        else { "" }
    )
    { shell: $hook.shell, rc: $hook.rc, state: (if $note == "" { "ok" } else { "fail" }), note: $note }
}

# Is this machine wired up? Reports only, writes nothing.
def "main doctor" [] {
    let store = (ae-file | path expand)
    let shells = (ae-hooks "source" | each {|h| ae-doctor-shell $h $store })
    let rows = (if ($store | path exists) { try { ae-parse } catch { [] } } else { [] })
    let store_ok = (($rows | length) > 0)
    let store_note = (if ($store | path exists) { $'($rows | length) aliases' } else { "missing" })
    let problems = (($shells | where state == "fail" | length) + (if $store_ok { 0 } else { 1 }))
    print "ae: doctor"
    for r in $shells {
        let tail = (if ($r.note | is-empty) { ae-tilde $r.rc } else { $r.note })
        print $"  ($r.state | fill -a left -w 6) ($r.shell | fill -a left -w 6) ($tail)"
    }
    print $"  ((if $store_ok { "ok" } else { "fail" }) | fill -a left -w 6) ("store" | fill -a left -w 6) (ae-tilde $store) ($store_note)"
    print $"  ((if $problems == 0 { "ok" } else { "fail" }) | fill -a left -w 6) (($shells | length)) shells, ($problems) (if $problems == 1 { "problem" } else { "problems" })"
    if $problems > 0 { exit 1 }
}

# Print the store as markdown.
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

# Print shell code, or write the nushell build.
def "main init" [
    what?: string      # a shell name, or a FILE to write nushell defs to
    --list
] {
    if $list { print (ae-shells | str join (char nl)); return }
    # `ae init bash` names a shell; `ae init PATH` names a file.
    if ($what != null) and ($what not-in (ae-shells)) {
        ae-emit "nu" $what
        return
    }
    ae-emit ($what | default (ae-current-shell))
}

# The store written on a first install.
def ae-starter [] {
    [
        "## git"
        ""
        "# status, short"
        "gs    git status -sb"
        "# diff one file"
        "gd    git diff {0}"
        "# commit with a message"
        "gc    git commit -m {0-}"
    ] | str join (char nl)
}
# `ae install` writes one hook line into each shell's startup file. A marker
# comment makes a second run leave the file alone.

# Hook line for bash and zsh. A stamp file holds the last loaded build's mtime,
# so one -nt test runs per prompt.
def ae-hook-sh [shell: string, file: string] {
    let b = $'"($file)"'
    let stamp = $'"${TMPDIR:-/tmp}/ae-($shell)-$$.stamp"'
    let tail = (if $shell == "bash" {
        'if [ -z "${_AE_HOOKED-}" ]; then _AE_HOOKED=1; PROMPT_COMMAND="_ae_reload${PROMPT_COMMAND:+;$PROMPT_COMMAND}"; fi'
    } else {
        'autoload -Uz add-zsh-hook; add-zsh-hook precmd _ae_reload'
    })
    [
        $'_ae_stamp=($stamp)'
        $'[ -r ($b) ] && . ($b)'
        $'touch -r ($b) "$_ae_stamp" 2>/dev/null'
        ('_ae_reload() { if [ ' + $b + ' -nt "$_ae_stamp" ]; then . ' + $b + '; touch -r ' + $b + ' "$_ae_stamp"; fi; }')
        $tail
    ] | str join "; "
}

# Hook line for fish. A function on the fish_prompt event, so no prompt
# function is wrapped.
def ae-hook-fish [file: string] {
    let b = $'"($file)"'
    [
        'set -g _ae_stamp /tmp/ae-fish-$fish_pid.stamp'
        ('function _ae_reload --on-event fish_prompt; if test ' + $b + ' -nt "$_ae_stamp"; source ' + $b + '; and touch -r ' + $b + ' "$_ae_stamp"; end; end')
        ('test -r ' + $b + '; and source ' + $b + '; and touch -r ' + $b + ' "$_ae_stamp"')
    ] | str join "; "
}

# One record per shell: its name, the file it reads at startup, and the line
# that loads the aliases there. `mode` is "source" (default) or "eval".
def ae-hooks [mode?: string] {
    let mode = ($mode | default "source")
    let home = ($nu.home-dir | path expand)
    let config = ($env.XDG_CONFIG_HOME? | default ($home | path join ".config"))
    let sh = (ae-build-path "bash")
    let fish = (ae-build-path "fish")
    let nuout = (ae-build-path "nu")
    let found = (which ae | get -o 0.path | default "")
    let live = (if $found == "" { "ae" } else { $found })
    # eval runs ae at each start.
    let evalsh = ('eval "$(' + $live + ' init)"')
    let bashline = (if $mode == "eval" { $evalsh } else { ae-hook-sh "bash" $sh })
    let zshline = (if $mode == "eval" { $evalsh } else { ae-hook-sh "zsh" $sh })
    let fishline = (if $mode == "eval" { $"($live) init fish | source" } else { ae-hook-fish $fish })
    [
        { shell: "bash", rc: ($home | path join ".bashrc"), line: $bashline }
        { shell: "zsh", rc: (($env.ZDOTDIR? | default $home) | path join ".zshrc"), line: $zshline }
        { shell: "fish", rc: ($config | path join "fish" "config.fish"), line: $fishline }
        { shell: "nu", rc: $nu.config-path, line: $"source '($nuout)'" }
    ]
}


# Ask which shells to hook. Empty answer means all of them.
def ae-pick [hooks: list] {
    print "ae: the hook line goes into the startup file of each shell you pick."
    for h in ($hooks | enumerate) {
        print $"  ($h.index + 1)  ($h.item.shell | fill -a left -w 6) ($h.item.rc)"
    }
    let answer = (input "  numbers or names, empty for all: " | str trim)
    if $answer == "" { return $hooks }
    let picks = (
        $answer | split row ',' | each {|p| $p | split words } | flatten
        | where {|p| $p != "" }
    )
    $hooks | enumerate | where {|h|
        ((($h.index + 1) | into string) in $picks) or ($h.item.shell in $picks)
    } | get item
}

# Append the marker block, or refresh the line under an existing one.
# Returns wrote, updated, kept, or dry.
def ae-hook-add [hook: record, store: path, dry: bool] {
    let marker = "# ae: aliases from"
    let text = (if ($hook.rc | path exists) { open --raw $hook.rc } else { "" })
    let lines = ($text | lines)
    let at = ($lines | enumerate | where {|l| $l.item | str starts-with $marker } | get -o 0.index)
    if $at != null {
        # A build line from an older ae: replace it, so the hook keeps up.
        if ($lines | get -o ($at + 1) | default "") == $hook.line { return "kept" }
        if $dry { return "dry" }
        let out = ($lines | update ($at + 1) $hook.line)
        $"($out | str join (char nl))(char nl)" | save --force $hook.rc
        return "updated"
    }
    if $dry { return "dry" }
    let block = [$'# ae: aliases from ($store)' $hook.line] | str join (char nl)
    let gap = (if ($text == "") or ($text | str ends-with (char nl)) { "" } else { char nl })
    mkdir ($hook.rc | path dirname)
    $"($text)($gap)($block)(char nl)" | save --force $hook.rc
    "wrote"
}

# Pick shells, write their hooks, build, and create the store.
def "main install" [
    --shells: string   # only these shells: bash, zsh, fish, nu
    --yes (-y)         # no prompt: every detected shell
    --eval             # hook the live form, which runs ae at each start
    --dry (-n)         # print the plan, write nothing
] {
    let file = (ae-file | path expand)
    let all = (ae-hooks (if $eval { "eval" } else { "source" }))
    let present = ($all | where {|h| (which $h.shell | is-not-empty) })
    if ($present | is-empty) {
        error make { msg: "no supported shell found. Install bash, zsh, fish, or nushell." }
    }
    let names = (
        if $shells == null { [] } else {
            $shells | split row ',' | each {|p| $p | split words } | flatten | where {|p| $p != "" } | uniq
        }
    )
    let unknown = ($names | where {|n| $n not-in (ae-shells) })
    if ($unknown | is-not-empty) {
        print --stderr $"unknown shell ($unknown | str join ', '). Use (ae-shells | str join ', ')."
        exit 2
    }
    let chosen = (
        if ($names | is-not-empty) {
            $present | where {|h| $h.shell in $names }
        } else if $yes or (not (is-terminal --stdin)) {
            $present
        } else {
            ae-pick $present
        }
    )
    let fresh = (not ($file | path exists))
    if not $dry {
        if $fresh {
            mkdir ($file | path dirname)
            ae-starter | save --force $file
        }
        # The hooks source these files, so they must exist before the run.
        ae-build-all | ignore
    }
    let done = ($chosen | each {|h| { shell: $h.shell, rc: $h.rc, state: (ae-hook-add $h $file $dry) } })
    let width = 7
    print "ae: install"
    for r in $done {
        print $"  ($r.state | fill -a left -w $width) ($r.rc)"
    }
    if ($chosen | is-empty) { print "  nothing picked" }
    let data = (if $dry { "dry" } else if $fresh { "created" } else { "kept" })
    print $"  ($data | fill -a left -w $width) ($file)"
    print $"  builds  (ae-build-dir)"
    if $dry { print "  no files written. Run again without --dry."; return }
    print "  check   every shell accepted its build"
}

# Manage the chezmoi run script.
def "main chezmoi" [
    action?: string   # add: install the run script; script: print it
    --force (-f)      # replace an existing run script
] {
    let file = (ae-file | path expand)
    let src = (ae-chezmoi-source)
    let rel = (ae-chezmoi-store-src)
    if $action == "script" { print -n (ae-chezmoi-script $rel); return }
    if $src == "" {
        error make { msg: "no chezmoi source directory. Install chezmoi, or set AL_CHEZMOI_SOURCE." }
    }
    let at = ($src | path join (ae-chezmoi-name))
    let present = ($at | path exists)
    if $action == "add" {
        if ($rel == "") and (not $force) {
            error make { msg: $"chezmoi does not carry ($file) yet. Run: chezmoi add ($file)" }
        }
        if $present and not $force {
            error make { msg: $"($at) exists. `ae chezmoi add --force` replaces it." }
        }
        mkdir $src
        ae-chezmoi-script $rel | save --force $at
        print $"wrote ($at)"
        if $rel == "" {
            print $"next: chezmoi add ($file), then: ae chezmoi add --force"
        }
        return
    }
    if $action != null {
        print --stderr $"unknown action ($action). Use add, or script."
        exit 2
    }
    let managed = (ae-chezmoi-managed)
    let state = (if $present { "(present)" } else { "(missing)" })
    let note = (if $managed == "" { "" } else { $"  (($managed))" })
    print $"source  ($src)"
    print $"data    ($file)($note)"
    print $"script  ($at)  ($state)"
    if $managed == "not managed" { print $"next: chezmoi add ($file)" }
    if not $present { print "next: ae chezmoi add" }
}

# Print a completion spec for one shell.
def "main complete" [shell?: string] {
    let s = ($shell | default (ae-current-shell))
    let t = (ae-target $s)
    let subs = (ae-commands | get name)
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
        print "`ae find` and `ae doc` keep the groups in file order."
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
