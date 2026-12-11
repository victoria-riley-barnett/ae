# alias engine

## Install
```sh
curl -fsSL https://raw.githubusercontent.com/victoria-riley-barnett/ae/main/install.sh | sh
```

## Use
- `ae` lists your aliases
- `ae xyz` search
- `ae add NAME BODY` add one, checked in every shell first
- `ae build`, `ae install` write the builds, hook the shells

Rows live in `$AL_FILE`, else `~/.config/ae/aliases.txt`, one alias per line:

```
## git
# short status
gs    git status -sb
gc    git commit -m {0-}
sz    nu: ^du -sh * | sort -h | tail -20
```

`{0}` is the first word, `{0-}` takes the rest of the line. A tag (`sh`, `bash`, `zsh`, `fish`, `nu`) keeps an alias out of the other shells.

`ae build` writes `aliases.bash`, `aliases.fish`, and `aliases.nu` beside the store. In Nu, `ae` prints a table.

Tests: `sh tests/verify.sh`.
