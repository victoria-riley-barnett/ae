# ae

One text file of aliases for bash, zsh, fish, and nushell. `ae`
renders the code and checks it with the target shell first.

The idea is mIRC aliases and
[AliasEngine](https://github.com/mikoskinen/AliasEngine). A zsh
plugin, `alias-engine`, came first (2025-2026); this repo inherits
its commits.

## Install

```sh
ln -s "$PWD/ae.nu" ~/.local/bin/ae
mkdir -p ~/.config/ae && cp aliases.txt ~/.config/ae/
```

`$AL_FILE` moves the data file. `$AL_NU_OUT` moves the nushell defs.

## The file

```sh
## git
# status, short
gs    git status -sb
# commit with a message
gc    git commit -m {0-}
## files
sz    nu: ^du -sh * | sort -h | tail
```

`##` opens a group. `#` documents the next alias. `{0}` takes one
word, `{1-}` takes the rest of the line. `nu:`, `sh:`, and `fish:`
limit an alias to a shell, and `sh:` covers bash and zsh. No tag
means every shell, and extra words pass through.

## Reload

```sh
eval "$(ae init)"              # bash, zsh
ae init fish | source          # fish
source ~/.cache/ae/aliases.nu  # nushell
```

`ae add`, `ae rm`, and `ae edit` rewrite the nushell file. For one
key in nushell, bind `source ~/.cache/ae/aliases.nu`.

## Commands

```
ae                    list
ae set [GROUP]        the groups, or one group
ae init [SHELL|FILE]  print shell code, or write nushell defs
ae find PATTERN       search names, docs, bodies
ae info NAME          one alias, with its rule
ae add NAME BODY...   append
ae import --from FILE take another shell's aliases
ae rm NAME            remove
ae edit [NAME]        open the file
ae test "gs -v"       print the expansion, run nothing
ae check [NAME...]    test each shell, exit 1 on a failure
ae doc                markdown overview
ae path               the data file
```

## Checks

`ae` runs the target shell on the new code before it prints or
writes: nushell sources the file, bash, zsh, and fish parse it. A
failure prints that shell's error and writes nothing.

## Extend

Shells are records in `ae-targets`: a name, a family, and the check
command. zsh carries the family `bash`, so one renderer serves
both. A tag may name any target, so a new record gets tags free.

## Needs

`nu`, to run `ae`. The generated code needs nothing.
`nu tests/verify.nu` checks the tool.
