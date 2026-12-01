# ae

aliases interop for bash, zsh, fish, and nushell.

```
ae                     list aliases
ae set                 describe the grouping system, and list the groups
ae set GROUP           list one group
ae init                print shell code for this shell
ae init FILE           write nushell defs to FILE
ae find PATTERN        search names, docs, and bodies
ae info NAME           the full definition of one alias

ae add NAME BODY...    append an alias
ae import --from FILE  add aliases from another shell's listing
ae rm NAME             remove an alias
ae test "gs -v"        preview what a line expands to

ae check [NAME...]     validate every alias, or only the ones named
ae doc                 markdown overview
ae path                print the data file path
```

Data: `$AL_FILE`, else `~/.config/ae/aliases.txt`

```
## group
# doc line for the alias below it
name body              plain command words: installed into every shell
name nu: body          nushell only
name sh: body          bash and zsh only
name fish: body        fish only
```

`{0}`, `{1}` are words. `{1-}` takes the rest of the line.

```
ln -s "$PWD/ae.nu" ~/.local/bin/ae
mkdir -p ~/.config/ae && cp aliases.txt ~/.config/ae/

eval "$(ae init)"              # bash, zsh
ae init fish | source          # fish
source ~/.cache/ae/aliases.nu  # nushell

nu tests/verify.nu             # the tool checks itself
```
