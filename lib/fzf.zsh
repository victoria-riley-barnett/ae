# ── keybind-graph: fzf interface ──
# Source after parsers.zsh

# ── fkb: fuzzy search all keybinds ──
fkb() {
    (( $+commands[fzf] )) || { echo >&2 "fzf required"; return 1; }
    kbg_all | fzf \
        --delimiter=$'\t' \
        --with-nth=1,2,3,4,5 \
        --color header:italic \
        --no-preview \
        --header 'KEYBIND SEARCH' \
        --bind='ctrl-s:execute(echo {4} | pbcopy)+abort' \
        --prompt='keybind> ' \
        "$@"
}

# ── fkb-<surface>: filter by surface ──
fkb-zellij() { kbg_all | grep '^zellij' | fzkb "zellij> "; }
fkb-zsh()    { kbg_all | grep '^zsh'    | fzkb "zsh> "; }

fzkb() {
    local prompt="${1:-keybind> }"
    (( $+commands[fzf] )) || { echo >&2 "fzf required"; return 1; }
    fzf --delimiter=$'\t' --with-nth=2,3,4,5 \
        --color header:italic \
        --no-preview \
        --header 'KEYBIND SEARCH' \
        --prompt="$prompt" "${@:2}"
}

# ── lsae: overview (overrides aliasEngine's basic version) ──
lsae() {
    echo "📁 Aliases ($ALIAS_FILE):"
    grep "^alias " "$ALIAS_FILE" | sed 's/alias //' | column -t -s "="
    echo ""
    echo "⌨️  Keybind surfaces:"
    for entry in "${_KBG_SOURCES[@]}"; do
        local label="${entry%%|*}"
        local rest="${entry#*|}"
        local parser="${rest#*|}"
        local count=$("$parser" 2>/dev/null | wc -l | tr -d ' ')
        echo "  $label → ${count:-0} entries"
    done
    echo ""
    echo "🔍 fkb — fuzzy search all  |  kbg_what <key> — quick lookup"
}
