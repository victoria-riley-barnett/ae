# ── keybind-graph: parsers ──
# Each function emits TSV: source\tcontext\tmode\tkeys\taction\tdescription
# Registered in _KBG_SOURCES array at bottom.

# ── zellij: parse config.kdl ──
_kbg_parse_zellij() {
    local config="${1:-$HOME/.zellij/config.kdl}"
    [[ -f "$config" ]] || return 0

    local -a mode_stack=("normal" "normal")
    local in_keybinds=0 brace_depth=0 in_bind=0 found_brace=0
    local bind_keys="" bind_action="" bind_exit_depth=0

    while IFS= read -r line; do
        [[ "$line" =~ ^[[:space:]]*// ]] && continue
        [[ -z "${line// }" ]] && continue

        local opens=$(grep -o '{' <<<"$line" | wc -l | tr -d ' ')
        local closes=$(grep -o '}' <<<"$line" | wc -l | tr -d ' ')

        if [[ $in_keybinds -eq 0 ]]; then
            [[ "$line" =~ ^keybinds ]] || continue
            in_keybinds=1; brace_depth=0; found_brace=0
            mode_stack=("normal" "normal")
        fi

        brace_depth=$(( brace_depth + opens - closes ))

        if [[ $found_brace -eq 0 ]]; then
            [[ $opens -gt 0 ]] && found_brace=1
            continue
        fi

        [[ $brace_depth -le 0 ]] && { in_keybinds=0; continue; }

        # ── multi-line bind accumulation ──
        if [[ $in_bind -eq 1 ]]; then
            if [[ $brace_depth -le $bind_exit_depth ]]; then
                bind_action="${bind_action//;/}"; bind_action="${bind_action//  / }"
                bind_action="${bind_action## }"; bind_action="${bind_action%% }"
                printf 'zellij\t%s\t%s\t%s\t%s\t%s\n' "${mode_stack[-1]#* }" "${mode_stack[-1]%% *}" "$bind_keys" "$bind_action" ""
                in_bind=0
            else
                [[ "$line" =~ ^[[:space:]]*([A-Za-z_]+) ]] && bind_action="${bind_action:+$bind_action }${match[1]}"
            fi
            continue
        fi

        # ── mode blocks ──
        if [[ "$line" =~ ^[[:space:]]*(pane|tab|resize|move|scroll|search|session|tmux|entersearch|renametab|renamepane)[[:space:]]*\{ ]]; then
            mode_stack+=("${match[1]}" "${match[1]}"); continue
        fi
        if [[ "$line" =~ ^[[:space:]]*shared_(except|among) ]]; then
            mode_stack+=("${mode_stack[-1]%% *}" "shared_${match[1]}"); continue
        fi
        if [[ "$line" =~ ^[[:space:]]*\}[[:space:]]*$ ]] && [[ $opens -eq 0 ]]; then
            [[ ${#mode_stack} -gt 2 ]] && mode_stack=(${mode_stack[1,$(( ${#mode_stack} - 2 ))]})
            continue
        fi

        # ── bind lines ──
        if [[ "$line" =~ ^[[:space:]]*bind[[:space:]]+\"([^\"]+)\"[[:space:]]+ ]]; then
            bind_keys="${match[1]}"
            if [[ "$line" =~ bind[[:space:]]+\"[^\"]+\"[[:space:]]+\{[[:space:]]*(.+)\}[[:space:]]*$ ]]; then
                local raw="${match[1]}"; raw="${raw//;/}"; raw="${raw//  / }"
                raw="${raw## }"; raw="${raw%% }"
                printf 'zellij\t%s\t%s\t%s\t%s\t%s\n' "${mode_stack[-1]#* }" "${mode_stack[-1]%% *}" "$bind_keys" "$raw" ""
            elif [[ "$line" =~ bind[[:space:]]+\"[^\"]+\"[[:space:]]+\{[[:space:]]*$ ]]; then
                in_bind=1; bind_action=""; bind_exit_depth=$(( brace_depth - 1 ))
            fi
        fi
    done < "$config"
}

# ── zsh: aliases from file + live, functions, bindkeys ──
_kbg_parse_zsh_aliases() {
    [[ -f "$ALIAS_FILE" ]] && while IFS= read -r line; do
        [[ "$line" =~ ^alias[[:space:]]+([^=]+)=[\"\']?(.+?)[\"\']?$ ]] || continue
        printf 'zsh\talias\tglobal\t%s\t%s\t%s\n' "${match[1]}" "${match[2]%[\"\']}" ""
    done < "$ALIAS_FILE"
}

_kbg_parse_zsh_functions() {
    [[ -f "$ALIAS_FILE" ]] && while IFS= read -r line; do
        [[ "$line" =~ ^([a-zA-Z_][a-zA-Z0-9_-]*)[[:space:]]*\(\) ]] || continue
        local n="${match[1]}"
        [[ "$n" =~ ^(_kbg|kbg_|fkb|ae|newae|rmae|lsae|fae|eae)$ ]] && continue
        printf 'zsh\tfunction\tglobal\t%s\t%s()\t%s\n' "$n" "$n" ""
    done < "$ALIAS_FILE"
}

_kbg_parse_zsh_bindkeys() {
    bindkey -L 2>/dev/null | while IFS= read -r line; do
        local mode="viins" keyseq="" widget=""
        if [[ "$line" =~ bindkey[[:space:]]+-M[[:space:]]+([^[:space:]]+)[[:space:]]+([^[:space:]]+)[[:space:]]+(.+)$ ]]; then
            mode="${match[1]}"; keyseq="${match[2]}"; widget="${match[3]}"
        elif [[ "$line" =~ bindkey[[:space:]]+([^[:space:]]+)[[:space:]]+(.+)$ ]]; then
            keyseq="${match[1]}"; widget="${match[2]}"
        fi
        [[ -n "$keyseq" ]] && printf 'zsh\tkeybind\t%s\t%s\t%s\t%s\n' "$mode" "$keyseq" "$widget" ""
    done
}

# ── zsh: alias-engine commands (ae/lsae/newae/rmae/fae/eae + fkb family) ──
_kbg_parse_zsh_aliasengine() {
    local entry name desc
    local -a entries=(
        "ae|show alias engine help"
        "newae <name> <cmd>|create a new alias"
        "rmae <name>|remove an alias"
        "lsae|list all aliases + keybind surfaces"
        "fae <pattern>|search aliases"
        "eae|edit the alias engine"
        "fkb|fuzzy search ALL keybinds"
        "fkb-zellij|fuzzy search zellij keybinds"
        "fkb-zsh|fuzzy search zsh keybinds"
        "kbg_what <key>|lookup what a key does"
        "kbg_all|dump full keybind TSV"
        "kbg_rebuild|force rebuild the keybind cache"
    )
    for entry in "${entries[@]}"; do
        name="${entry%%|*}"; desc="${entry#*|}"
        printf 'zsh\talias-engine\tglobal\t%s\t%s\t%s\n' "$name" "$desc" ""
    done
}

_kbg_parse_zsh() {
    _kbg_parse_zsh_aliases
    _kbg_parse_zsh_functions
    _kbg_parse_zsh_bindkeys
    _kbg_parse_zsh_aliasengine
}

# ── ghostty: keybind = trigger=action ──
_kbg_parse_ghostty() {
    local config="${1:-$HOME/.ghostty/config}"
    [[ -f "$config" ]] || return 0
    while IFS= read -r line; do
        [[ "$line" =~ ^[[:space:]]*(#|$) ]] && continue
        [[ "$line" =~ ^[[:space:]]*keybind[[:space:]]*=[[:space:]]*(.+)=(.+)$ ]] || continue
        printf 'ghostty\tglobal\tglobal\t%s\t%s\t%s\n' "${match[1]}" "${match[2]}" ""
    done < "$config"
}

# ── Registry: add new surfaces here ──
_KBG_SOURCES=(
    "zellij|$HOME/.zellij/config.kdl|_kbg_parse_zellij"
    "zsh|$ALIAS_FILE|_kbg_parse_zsh"
    "ghostty|$HOME/.ghostty/config|_kbg_parse_ghostty"
)

# ── Cache ──
_KBG_CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/keybind-graph/tsv"
_KBG_CACHE_TTL=3600  # seconds

_kbg_cache_valid() {
    [[ -f "$_KBG_CACHE" ]] || return 1
    local age=$(($(date +%s) - $(stat -f %m "$_KBG_CACHE" 2>/dev/null || stat -c %Y "$_KBG_CACHE" 2>/dev/null)))
    [[ $age -lt $_KBG_CACHE_TTL ]]
}

_kbg_rebuild() {
    mkdir -p "$(dirname "$_KBG_CACHE")"
    for entry in "${_KBG_SOURCES[@]}"; do
        local label="${entry%%|*}"
        local rest="${entry#*|}"
        local cfg_path="${rest%%|*}"
        local parser="${rest#*|}"
        "$parser" "$cfg_path" 2>/dev/null
    done | sort -t$'\t' -k1,1 -k2,2 -k3,3 > "$_KBG_CACHE"
}

# ── Run all parsers (cached) ──
kbg_all() {
    if ! _kbg_cache_valid; then
        _kbg_rebuild
    fi
    cat "$_KBG_CACHE"
}

# ── Force rebuild ──
kbg_rebuild() {
    rm -f "$_KBG_CACHE"
    _kbg_rebuild
    echo "✅ keybind cache rebuilt ($(wc -l < "$_KBG_CACHE" | tr -d ' ') entries)"
}

# ── kbg_what: lookup a key ──
kbg_what() {
    local key="${1:?usage: kbg_what <key>}"
    kbg_all | grep -iF "$key" | awk -F'\t' '
        BEGIN { printf "%-10s %-18s %-12s %-20s %s\n", "SOURCE", "CONTEXT", "MODE", "KEYS", "ACTION" }
        { printf "%-10s %-18s %-12s %-20s %s\n", $1, $2, $3, $4, $5 }'
}
