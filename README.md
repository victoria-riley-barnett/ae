# aliasEngine → keybind-graph

Super simple alias manager, now with full keybind discovery across your interaction surface.

## What it does

**Alias management** (original):
- `ae` — show help
- `newae <name> <cmd>` — create alias
- `rmae <name>` — remove alias
- `lsae` — list aliases + keybind surface summary
- `fae <pattern>` — search aliases
- `eae` — edit engine file

**Keybind graph** (new):
- `keybinds` — fuzzy search aliases + ghostty + custom binds (zellij/function surface stays available via `kbg_what` + `keybinds-zellij`)
- `keybinds-zellij` — fuzzy search zellij keybinds only
- `kbg_what <key>` — lookup what a key does across all surfaces
- `kbg_all` — dump full normalized keybind TSV

## Architecture

```
aliasEngine/
├── aliasEngine.zsh       # Entry: alias commands + loads lib/ (sourced from ~/.zsh/plugin/aliasEngine.zsh)
├── lib/
│   ├── parsers.zsh       # TSV parsers: zellij config.kdl, zsh (aliases/functions
│   │                     #   from alias.zsh + .zshrc, live bindkeys, engine cmds), ghostty
│   └── fzf.zsh           # keybinds / keybinds-zsh / keybinds-zellij fuzzy search, lsae overview,
│                         #   kbg_what lookup, Ctrl+E zle widget, 1h-TTL cache
│                         #   (invalidated immediately when any source file changes)
└── README.md
```

`~/.zsh/plugin/aliasEngine.zsh` is a thin loader for the entry; `~/.zsh/plugin/fzf.zsh`
binds the widgets (`^P`/`^O`/`^E` in viins, `^E` also in vicmd).

## TSV format

All parsers emit: `source\tcontext\tmode\tkeys\taction\tdescription`

`kbg_all` unions all parsers, sorted by source/context/mode.

## Installation

```zsh
source ~/projects/tech/aliasEngine/aliasEngine.zsh
```

Or in `.zshrc` — aliasEngine sources keybind-graph automatically if found.

## Parsing other configs

Each parser in `parsers/` is self-contained. Add a new one with the same TSV contract, then register it in `keybind-graph.zsh`'s `kbg_all()`.
