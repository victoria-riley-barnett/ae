# ae

One text file of aliases for bash, zsh, fish, and nushell.

```
ae                    list
ae set [GROUP]        groups, or one group
ae init [SHELL|FILE]  print shell code, or write nushell defs
ae find PATTERN       search
ae info NAME          one alias
ae add NAME BODY...   append
ae import --from FILE take another shell's aliases
ae rm NAME            remove
ae edit [NAME]        open the file
ae test "gs -v"       print the expansion, run nothing
ae check [NAME...]    test each shell, exit 1 on a failure
ae doc                markdown overview
ae path               the data file
```

```
## git
# status, short
gs    git status -sb
# commit with a message
gc    git commit -m {0-}
sz    nu: ^du -sh * | sort -h | tail
```

`##` is a group. `#` documents the next alias. `{0}` is one word,
`{1-}` the rest. `nu:`, `sh:`, `fish:` limit an alias; `sh:` covers
bash and zsh. No tag means every shell. Extra words pass through.

```
ln -s "$PWD/ae.nu" ~/.local/bin/ae
mkdir -p ~/.config/ae && cp aliases.txt ~/.config/ae/

eval "$(ae init)"              # bash, zsh
ae init fish | source          # fish
source ~/.cache/ae/aliases.nu  # nushell
```

`ae` runs the target shell on the new code first: a failure prints
that error and writes nothing. `$AL_FILE` and `$AL_NU_OUT` move the
data file and the nushell defs.

`nu`, to run `ae`. The generated code needs nothing.
`nu tests/verify.nu` checks the tool.

mIRC aliases and [AliasEngine](https://github.com/mikoskinen/AliasEngine);
the zsh plugin `alias-engine` (2025-2026) is the ancestor in `git log`.
