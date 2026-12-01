# ae

Aliases in one text file, installed into bash, zsh, fish, and
nushell.

Each line is one alias. `##` starts a group. One `#` line documents
the alias below it. `{0}` and `{1-}` take words from the command
line. `ae` runs the target shell on the generated code before it
prints or writes, so broken code never reaches your shell. The tool
is one Nushell script, so there is nothing to build.

The design follows mIRC aliases, and the small
[AliasEngine](https://github.com/mikoskinen/AliasEngine)
reimplementation of them: write a line, give it parameters, list
what exists, edit it in place.

The first version was a zsh plugin, `alias-engine` (2025-2026):
`newae`, `rmae`, `lsae`, `fae`, `eae` over an in-memory array. This
rewrite inherits its commits, so `git log --oneline` starts there.

## Quickstart

You need nushell, written against 0.117, and nothing else.

### 1. Install

```sh
ln -s "$PWD/ae.nu" ~/.local/bin/ae
mkdir -p ~/.config/ae
cp aliases.txt ~/.config/ae/aliases.txt
```

Skip the copy if you already have a data file.

### 2. Find the data file

The data file holds your aliases. `ae path` prints it:

```
$ ae path
/Users/v/.config/ae/aliases.txt
```

Set `$AL_FILE` to move the file, for example into a notes vault.
Without it, `ae` reads `$XDG_CONFIG_HOME/ae/aliases.txt`, else
`~/.config/ae/aliases.txt`.

### 3. Add the first alias

```sh
ae add hello echo hi
```

The command appends one line to the data file. Look at the code
before you use it:

```
$ ae test "hello world"
echo hi world
```

`ae test` prints the line that would run. It runs nothing.

### 4. Reload per shell

Put one line in the startup file of your shell. Then run that line
in a shell that is already open.

- bash, in `~/.bashrc`: `eval "$(ae init)"`
- zsh, in `~/.zshrc`: `eval "$(ae init)"`
- fish, in `~/.config/fish/config.fish`: `ae init fish | source`
- nushell, in `config.nu`: `source ~/.cache/ae/aliases.nu`

`ae add` already wrote the nushell file, so `hello` works after the
next reload. The Shell integration section gives a one-key reload.

## The file format

One line per alias. The name comes first, then the body:

```
## git
# status, short
gs    git status -sb
# diff one file
gd    git diff {0}
# commit with a message
gc    git commit -m {0-}
```

Rules:

- `## words` opens a group. `ae set`, `ae list`, and `ae doc` keep
  the groups in file order.
- `# words` documents the alias on the next line. A blank line
  clears the doc, so end a comment block with a blank line.
- `name body` installs into every shell.
- `name nu: body`, `name sh: body`, or `name fish: body` limits the
  alias to those shells. `sh:` covers bash and zsh. `bash:` and
  `zsh:` mean the same as `sh:`.
- `{0}` and `{1}` take one word each. `{1-}` takes the rest of the
  line.
- If the body has no slot, extra words pass to the command, as an
  alias does.
- If the body starts with `cd`, nushell keeps the new directory.

## Commands

- `ae` or `ae list` — every alias, with group, tag, doc, and body.
- `ae list PATTERN` — only the aliases that match. `--json` prints
  records.
- `ae set` — the grouping rules, then the group names.
- `ae set GROUP` — one group.
- `ae init` — shell code for the shell that `ae` runs in.
- `ae init SHELL` — shell code for `nu`, `bash`, `zsh`, or `fish`.
- `ae init FILE` — write nushell defs to FILE, after the check.
- `ae init --list` — the four shell names.
- `ae find PATTERN` — search names, docs, and bodies.
- `ae info NAME` — slots, doc, body, tag, and group of one alias.
- `ae add NAME BODY...` — append an alias, then check every shell.
- `ae import --from FILE [shell]` — add aliases that another shell
  already declares. The tag defaults to `sh`. `--dry` prints what
  would change. Existing names stay untouched.
- `ae rm NAME` — remove an alias and its doc line.
- `ae edit [NAME]` — open the file, or the line of NAME, in
  `$VISUAL`, else `$EDITOR`, else `vi`. Then sync and run
  `ae check`.
- `ae test "LINE"` — the expansion of LINE. Runs nothing.
- `ae check [NAME...]` — test every alias, or the named ones, in
  each shell.
- `ae doc` — markdown overview, by group.
- `ae sync` — rewrite the file that nushell sources.
- `ae complete [SHELL]` — completion code for that shell.
- `ae path` — the data file path.
- `ae version` — the version string, `0.1.0`.

## Shell integration

bash, in `~/.bashrc`, and zsh, in `~/.zshrc`:

```sh
eval "$(ae init)"
```

fish, in `~/.config/fish/config.fish`:

```fish
ae init fish | source
```

nushell cannot make commands from a runtime `eval`, so it reads a
file. In `config.nu`:

```nu
source ~/.cache/ae/aliases.nu
```

`ae add`, `ae rm`, and `ae edit` rewrite that file after a check.
After a hand edit of `aliases.txt`, run `ae sync` first. Set
`$AL_NU_OUT` to move the file. The default is
`~/.cache/ae/aliases.nu`.

A keybinding gives nushell one keystroke for the source step:

```nu
$env.config.keybindings = ($env.config.keybindings | append {
    name: aliases_reload
    modifier: alt
    keycode: char_r
    mode: [emacs vi_insert vi_normal]
    event: {
        send: executehostcommand
        cmd: "source ~/.cache/ae/aliases.nu"
    }
})
```

## What is checked

Before `ae` prints or writes code, it runs one command per shell:

- nushell: `nu --no-config-file -c 'source FILE'`
- bash: `bash --noprofile --norc -n FILE`
- fish: `fish -n FILE`

zsh uses the bash check, because both render the same code.

If a check fails, the command exits non-zero and prints the error
from that shell. `ae init` then prints no code. `ae add` keeps the
old file.

`ae check` runs all three checks and prints one row for each shell.
It also lists problems in the file: a missing slot number, a
duplicate name, and a tail slot that is not last. It exits 1 when a
shell fails or when the file has a problem, so a script can test it.

These parts are not checked: what the body does at run time, and
whether the command exists. Nushell catches an unknown flag of its
own commands, because its parser rejects it. The other shells catch
syntax only, so a bad flag passes there.

## Extending it

One table holds the shells. `ae-targets` in `ae.nu` lists the four
records. A record gives the name, the family, the check command,
and how the check reads a file. Shells in one family share output:
zsh reads the bash code, so both carry the family `bash`.

To add a shell:

1. Add a record to `ae-targets`.
2. Add a branch to `ae-render` that turns one row into that
   shell's code.
3. Add a branch to `main complete` if that shell completes.

A tag may name any shell in the table, so `elvish: body` works as
soon as a record exists. An unknown tag is not a tag: the whole
line stays a body, and `ae check` reports the breakage.

Other tools can read the same file. `ae list --json` prints records
with name, body, tag, doc, group, and line. `ae init SHELL` prints
code and writes nothing. `ae path` names the data file.

A shell's own aliases come across with `ae import`. Dump them first,
then import the dump:

```sh
bash -ic 'alias -p' > /tmp/bash-aliases
zsh -ic 'alias -L' > /tmp/zsh-aliases
fish -c 'abbr --show' > /tmp/fish-aliases
nu -c 'scope aliases | to text' > /tmp/nu-aliases

ae import --from /tmp/bash-aliases --dry
```

The parser takes `alias name='body'`, `alias name = body`, and
`abbr -a name body`. It drops the outer quotes. A line that does not
start with `alias` or `abbr` is ignored. Bodies are not translated,
so import from the shell whose syntax you wrote: the tag defaults to
`sh`, and `ae import nu --from FILE` tags the bodies `nu`.

## Verify

`nu tests/verify.nu` checks the whole tool without touching your
files. It points `$AL_FILE` and `$AL_NU_OUT` at a temp directory,
then tests each command and each shell. A shell that is not
installed prints `SKIP`.

## Limits

- The bash and zsh check reads syntax only. It does not run a body,
  so a bad flag passes the check.
- If `fish` is not installed, the fish check is skipped. That shell
  stays unverified.
- A `##` heading is the group name, so a heading cannot hold prose.
- A `#` line documents the alias below it. A comment attaches to the
  next alias unless a blank line follows it.
- `ae edit` runs `ae check`, but it does not rewrite the nushell
  file. Run `ae sync` after it.
- `ae init FILE` writes nushell defs only, because nushell reads
  its commands from a file.
- `ae check` runs the target shell, so a rule that covers only
  `nu:` costs one nushell start per check.
