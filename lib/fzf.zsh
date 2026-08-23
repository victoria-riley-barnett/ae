# ── keybind-graph: fzf interface ──
# Source after parsers.zsh

# ── fkb search data: aliases + ghostty + custom binds only ──
# zellij/functions/help stay in the cache (kbg_what, fkb-zellij),
# but the main search is scoped to what you actually type or press.
kbg_fkb_data() {
    kbg_all | awk -F'\t' '
        $1=="zsh" && $2=="alias"   { print "alias\t" $4 "\t" $5 }
        $1=="ghostty"               { print "ghostty\t" $4 "\t" $5 }
        $1=="zsh" && $2=="keybind"  { print "bind\t" $4 " (" $3 ")\t" $5 }
    '
}

# ── fkb: Ctrl+R-style search over aliases + keybinds ──
# Compact height like the other fzf searches; Enter on an alias
# (widget path) inserts the name into the buffer.
fkb() {
    (( $+commands[fzf] )) || { echo >&2 "fzf required"; return 1; }
    # same box as fzf-file-widget: under the cursor, compact, reverse layout
    kbg_fkb_data | fzf \
        --height 40% --min-height 20+ --bind=ctrl-z:ignore --reverse \
        --delimiter=$'\t' \
        --with-nth=2,3 \
        --nth=2,3 \
        --no-preview \
        --prompt='fkb> ' \
        "$@"
}

# ── fkb-<surface>: niche lookups against the full graph ──
fkb-zellij() { kbg_all | grep '^zellij' | fzkb "zellij> "; }
fkb-zsh()    { kbg_all | grep '^zsh'    | fzkb "zsh> "; }

fzkb() {
    local prompt="${1:-keybind> }"
    (( $+commands[fzf] )) || { echo >&2 "fzf required"; return 1; }
    fzf --height 40% --min-height 20+ --bind=ctrl-z:ignore --reverse \
        --delimiter=$'\t' --with-nth=2,3,4,5 \
        --no-preview \
        --prompt="$prompt" "${@:2}"
}

# ── lsae: overview (overrides aliasEngine's basic version) ──
lsae() {
    echo "📁 Aliases:"
    local file
    for file in "${_KBG_ZSH_FILES[@]}"; do
        [[ -f "$file" ]] || continue
        grep -E "^[[:space:]]*alias " "$file" | sed -E 's/^[[:space:]]*alias //' | column -t -s "="
    done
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

# ── zle widget: Ctrl+E keybind search (bound in plugin/fzf.zsh) ──
_kbg_fzf_widget() {
    if ! type fkb &>/dev/null; then
        source "${HOME}/projects/aliasEngine/aliasEngine.zsh" 2>/dev/null
    fi
    if type fkb &>/dev/null; then
        zle -I
        local sel
        sel="$(fkb < /dev/tty)"
        zle redisplay
        # like Ctrl+R: a picked alias lands in the buffer, ready to run
        if [[ "$sel" == alias$'\t'* ]]; then
            local name="${sel#*$'\t'}"
            name="${name%%$'\t'*}"
            LBUFFER+="$name"
        fi
    else
        zle -M "fkb not found — is aliasEngine sourced?"
    fi
}
zle -N _kbg_fzf_widget 2>/dev/null
