#!/bin/zsh

ae() {
    echo "🔧 Alias Engine Commands:"
    echo ""
    echo "  ae                    Show this help"
    echo "  newae <name> <cmd>    Create new alias"
    echo "  rmae <name>           Remove alias"
    echo "  lsae                  List all aliases + keybind surfaces"
    echo "  fae <pattern>         Search aliases"
    echo "  eae                   Edit Alias Engine"
    echo ""
    echo "⌨️  Keybind Graph:"
    echo "  keybinds              Search aliases + ghostty + custom binds"
    echo "  keybinds-zellij       Fuzzy search zellij"
    echo "  keybinds-zsh          Fuzzy search zsh"
    echo "  kbg_what <key>        What does this key do?"
    echo "  kbg_all               Dump full keybind TSV"
}

ALIAS_FILE="$HOME/.zsh/plugin/alias.zsh"

# Engine root, derived from this file's own location — nothing hardcoded, so
# moving the checkout can't break it. `(%):-%x` is the currently-executing
# file even when sourced; `:A` resolves symlinks to an absolute path.
_AE_ROOT="${${(%):-%x}:A:h}"
ALIAS_ENGINE="$_AE_ROOT/aliasEngine.zsh"

newae() {
    if [ $# -lt 2 ]; then
        echo "Usage: newalias <name> <command>"
        return 1
    fi
    local name="$1"; shift
    local command="${*//\~/$HOME}"
    sed -i '' "/^alias $name=/d" "$ALIAS_FILE" 2>/dev/null
    echo "alias $name=\"$command\"" >> "$ALIAS_FILE"
    alias "$name=$command"
    echo "✅ Added: $name='$command'"
}

rmae() {
    local name="${1:?Usage: rmalias <name>}"
    sed -i '' "/^alias $name=/d" "$ALIAS_FILE" 2>/dev/null
    unalias "$name" 2>/dev/null
    echo "✅ Removed: $name"
}

lsae() {
    echo "📁 Current aliases:"
    grep "^alias " "$ALIAS_FILE" | sed 's/alias //' | column -t -s "="
}

fae() {
    local pattern="${1:?Usage: falias <pattern>}"
    grep -i "alias.*$pattern" "$ALIAS_FILE" | sed 's/alias //'
}

eae() {
    nvim "$ALIAS_ENGINE"
    source "$ALIAS_ENGINE"
    type kbg_rebuild &>/dev/null && kbg_rebuild
}

# ── Load keybind graph ──
# _AE_ROOT stays set on purpose: lib/ resolves its own siblings through it,
# and the cache check in parsers.zsh watches these files for modification.
if [[ -f "$_AE_ROOT/lib/parsers.zsh" ]]; then
    source "$_AE_ROOT/lib/parsers.zsh"
fi
if [[ -f "$_AE_ROOT/lib/fzf.zsh" ]]; then
    source "$_AE_ROOT/lib/fzf.zsh"
fi
