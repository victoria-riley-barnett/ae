# ae

Aliases in one text file, installed into bash, zsh, fish, and nushell.

`ae` reads a plain text file, renders shell code for the shell you ask for, and
checks that code with that shell before you source it. The file is the wiki: one
line per alias, headings, doc lines, and parameters. The command is a single
Nushell script, so there is nothing to build.

This follows the shape mIRC aliases had, and the small
[AliasEngine](https://github.com/mikoskinen/AliasEngine) reimplementation of
them: write a line, give it parameters, list what exists, edit it in place.

The first version was a zsh plugin, `alias-engine` (2025-2026): `newae`, `rmae`,
`lsae`, `fae`, `eae` over an in-memory array. That repo is retired, and this
rewrite inherits its commits. `git log --oneline` starts there.

## Install

```sh
ln -s "$PWD/ae.nu" ~/.local/bin/ae
mkdir -p ~/.config/ae && cp aliases.txt ~/.config/ae/aliases.txt
```

Nushell is the only dependency, and only for the tool itself. The generated code
is plain bash, zsh, fish, or nushell. Written against nushell 0.117.

## The file

```sh
## git

# plain git
g     git
# status, short
gs    git status -sb
# diff one file
gd    git diff {0}
# commit with a message
gc    git commit -m {0-}

## files

# biggest things here, nushell's du
sz    nu: ^du -sh * | sort -h | tail -20
```

- `## group` starts a section, which groups `ae list` and `ae doc`.
- `# words` documents the alias below it.
- `name body` installs into every shell.
- `name nu: body`, `sh:`, or `fish:` installs into one family. `sh:` covers bash
  and zsh.
- `{0}`, `{1}` take one word. `{1-}` takes the rest of the line, joined.
- A body with no slots passes unknown arguments through, like `alias`.
- A body that starts with `cd` keeps the directory change in nushell too.

## Shell integration

bash and zsh, in `~/.bashrc` or `~/.zshrc`:

```sh
eval "$(ae init)"
```

fish, in `~/.config/fish/config.fish`:

```fish
ae init fish | source
```

nushell cannot define commands from a runtime `eval`, so it reads a file. In
`config.nu`:

```nu
source ~/.cache/ae/aliases.nu
```

Every `ae add`, `ae rm`, and `ae edit` rewrites that file after a check, so a
`source` is enough to reload. After editing `aliases.txt` by hand, run `ae sync`
first. Set `$AL_NU_OUT` to move the file.

Reload:

| Shell | Reload |
| --- | --- |
| bash, zsh | `eval "$(ae init)"` |
| fish | `ae init fish \| source` |
| nushell | `source ~/.cache/ae/aliases.nu` |

For a hand edit in nushell, run `ae sync` before that `source`.

A keybinding gives nushell one keystroke for the source step:

```nu
$env.config.keybindings = ($env.config.keybindings | append {
    name: aliases_reload
    modifier: alt
    keycode: char_r
    mode: [emacs vi_insert vi_normal]
    event: { send: executehostcommand, cmd: "source ~/.cache/ae/aliases.nu" }
})
```

## Commands

```sh
ae                 list every alias
ae find git        search names, docs, and bodies
ae show gd         one alias, with its rule
ae add x "rex ls"  append an alias
ae rm x            remove an alias
ae edit gd         open the file at that line ($VISUAL, $EDITOR, then vi)
ae test "gc hi"    show the expansion, run nothing
ae doc             markdown overview
ae sync            rewrite the file nushell sources
ae check           validate every shell's output (--json for records)
ae init [shell]    print shell code (--list names the shells)
ae complete bash   completion script
ae path            the data file
```

`$AL_FILE` overrides the data file, so the file can live in a notes vault.
For completion, `ae complete bash` prints a `complete` line, `ae complete zsh`
prints a `_ae` file, and `ae complete fish` prints `complete -c` lines.

## Checking

`ae init` renders the file, then runs it through the target shell before
printing:

| Shell | Check | Catches |
| --- | --- | --- |
| nushell | `nu -c 'source file'` | syntax, unknown flags, bad builtin names |
| bash, zsh | `bash -n` | syntax |
| fish | `fish -n` | syntax |

If the check fails, `ae init` exits non-zero and prints the shell's own error, so
a broken alias never replaces a working file. `ae init nu --out` writes only
after the check passes.

## Limits

- bash and zsh can only be checked for syntax, because a function body is not
  parsed until it runs.
- fish is skipped when `fish` is not installed.
- nushell needs a file, so it has no `eval` reload.
