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
- `fkb` — fuzzy search ALL keybinds (zellij + zsh + ghostty)
- `fkb-zellij` — fuzzy search zellij keybinds only
- `kbg_what <key>` — lookup what a key does across all surfaces
- `kbg_all` — dump full normalized keybind TSV

## Architecture

```
aliasEngine/
├── aliasEngine.zsh       # Core engine (aliases + help)
├── keybind-graph.zsh     # Unified collector + fzf interface
├── lib/
│   └── common.zsh        # Shared vars, _kbg_emit helper
├── parsers/
│   ├── zellij.zsh        # Parses ~/.zellij/config.kdl → TSV
│   ├── zsh.zsh           # Aliases, functions, bindkeys from live session
│   └── ghostty.zsh       # Parses ~/.ghostty/config → TSV
└── README.md
```

## TSV format

All parsers emit: `source\tcontext\tmode\tkeys\taction\tdescription`

`kbg_all` unions all parsers, sorted by source/context/mode.

## Installation

```zsh
source ~/projects/aliasEngine/aliasEngine.zsh
```

Or in `.zshrc` — aliasEngine sources keybind-graph automatically if found.

## Parsing other configs

Each parser in `parsers/` is self-contained. Add a new one with the same TSV contract, then register it in `keybind-graph.zsh`'s `kbg_all()`.
