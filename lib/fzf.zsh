# ── keybind-graph: fzf interface ──
# Source after parsers.zsh

# ── keybinds search data: aliases + ghostty + custom binds only ──
# zellij/functions/help stay in the cache (kbg_what, keybinds-zellij),
# but the main search is scoped to what you actually type or press.
kbg_keybinds_data() {
    kbg_all | awk -F'\t' '
        $1=="zsh" && $2=="alias"   { print "alias\t" $4 "\t" $5 }
        $1=="ghostty"               { print "ghostty\t" $4 "\t" $5 }
        $1=="zsh" && $2=="keybind"  { print "bind\t" $4 " (" $3 ")\t" $5 }
    '
}

# ── keybinds: Ctrl+R-style search over aliases + keybinds ──
# Same box as fzf-file-widget: under the cursor, compact, reverse layout.
# Enter on an alias (widget path) inserts the name into the buffer.
keybinds() {
    (( $+commands[fzf] )) || { echo >&2 "fzf required"; return 1; }
    kbg_keybinds_data | fzf \
        --height 40% --min-height 20+ --bind=ctrl-z:ignore --reverse \
        --multi \
        --header 'KEYBIND SEARCH' \
        --delimiter=$'\t' \
        --with-nth=2,3 \
        --nth=2,3 \
        --no-preview \
        --prompt='keybinds> ' \
        "$@"
}

# ── keybinds-<surface>: niche lookups against the full graph ──
keybinds-zellij() { kbg_all | grep '^zellij' | keybinds-fzf "zellij> "; }
keybinds-zsh()    { kbg_all | grep '^zsh'    | keybinds-fzf "zsh> "; }

keybinds-fzf() {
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
    echo "🔍 keybinds — fuzzy search  |  kbg_what <key> — quick lookup"
}

# ── zle widget: Ctrl+E keybind search (bound in plugin/fzf.zsh) ──
_kbg_keybinds_widget() {
    if ! type keybinds &>/dev/null; then
        source "${HOME}/projects/aliasEngine/aliasEngine.zsh" 2>/dev/null
    fi
    if type keybinds &>/dev/null; then
        zle -I
        local sel
        sel="$(keybinds < /dev/tty)"
        zle redisplay
        # like Ctrl+R: picked aliases land in the buffer, ready to run.
        # --multi means sel may be several lines — insert every alias name.
        if [[ -n "$sel" ]]; then
            local line name
            while IFS= read -r line; do
                [[ "$line" == alias$'\t'* ]] || continue
                name="${line#*$'\t'}"
                name="${name%%$'\t'*}"
                LBUFFER+="$name "
            done <<< "$sel"
            LBUFFER="${LBUFFER% }"
        fi
    else
        zle -M "keybinds not found — is aliasEngine sourced?"
    fi
}
zle -N _kbg_keybinds_widget 2>/dev/null
