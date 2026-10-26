# ── keybind-graph: parsers ──
# Each function emits TSV: source\tcontext\tmode\tkeys\taction\tdescription
# Registered in _KBG_SOURCES array at bottom.

# Engine root — set by aliasEngine.zsh; derived from this file's own path when
# parsers.zsh is sourced standalone. `:h:h` strips lib/<file>.
: "${_AE_ROOT:=${${(%):-%x}:A:h:h}}"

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

# ── zsh config files indexed for aliases + functions ──
# The live surface lives across these files, not just alias.zsh —
# keep this list in sync with what ~/.zsh/.zshrc actually sources.
: "${ALIAS_FILE:=$HOME/.zsh/plugin/alias.zsh}"
_KBG_ZSH_FILES=(
    "$ALIAS_FILE"
    "$HOME/.zsh/.zshrc"
)

# ── zsh: aliases from files + live, functions, bindkeys ──
# Live `alias` runs last (after files) so runtime-defined aliases —
# e.g. zsh's own run-help/which-command autoloads, plugin-set aliases —
# always make the graph even when no file declares them.
_kbg_parse_zsh_aliases() {
    local file line val
    for file in "${_KBG_ZSH_FILES[@]}"; do
        [[ -f "$file" ]] || continue
        while IFS= read -r line; do
            # allow leading indent — .zshrc blocks (if command -v …) are indented.
            # NOTE: (.+?) is NOT valid in zsh ERE (repetition-operator operand
            # invalid) — the old lazy form silently matched nothing. Greedy +
            # explicit strip instead.
            [[ "$line" =~ ^[[:space:]]*alias[[:space:]]+([^=]+)=[\"\']?(.+)[\"\']?$ ]] || continue
            val="${match[2]%% #*}"      # drop trailing comment
            # NOTE: glob `[[:space:]]*` = class + any-string (not Kleene) — loop instead
            while [[ "$val" =~ [[:space:]]$ ]]; do
                val="${val%[[:space:]]}" # drop one trailing whitespace char
            done
            val="${val%[\"\']}"         # drop one trailing quote
            printf 'zsh\talias\tglobal\t%s\t%s\t%s\n' "${match[1]}" "$val" ""
        done < "$file"
    done
    # live layer — raw values from the aliases array; `alias` output
    # re-quotes (aimd → 'noglob … '\''…'\''), which would dodge dedupe.
    # sort -u in _kbg_rebuild collapses rows identical to file rows.
    local name
    for name in "${(k)aliases[@]}"; do
        printf 'zsh\talias\tglobal\t%s\t%s\t%s\n' "$name" "${aliases[$name]}" ""
    done
}

_kbg_parse_zsh_functions() {
    local file line
    for file in "${_KBG_ZSH_FILES[@]}"; do
        [[ -f "$file" ]] || continue
        while IFS= read -r line; do
            # allow leading indent — same .zshrc block rationale
            [[ "$line" =~ ^[[:space:]]*([a-zA-Z_][a-zA-Z0-9_-]*)[[:space:]]*\(\) ]] || continue
            local n="${match[1]}"
            [[ "$n" =~ ^(_kbg.*|kbg_|keybinds(-.*)?|ae|newae|rmae|lsae|fae|eae)$ ]] && continue
            printf 'zsh\tfunction\tglobal\t%s\t%s()\t%s\n' "$n" "$n" ""
        done < "$file"
    done
}

_kbg_parse_zsh_bindkeys() {
    bindkey -L 2>/dev/null | while IFS= read -r line; do
        # -R range binds are zsh defaults (" " to "~" self-insert, …) —
        # noise for a search UI, and they misparse (keyseq becomes "-R")
        [[ "$line" =~ ^bindkey[[:space:]]+-R ]] && continue
        local mode="viins" keyseq="" widget=""
        if [[ "$line" =~ bindkey[[:space:]]+-M[[:space:]]+([^[:space:]]+)[[:space:]]+([^[:space:]]+)[[:space:]]+(.+)$ ]]; then
            mode="${match[1]}"; keyseq="${match[2]}"; widget="${match[3]}"
        elif [[ "$line" =~ bindkey[[:space:]]+([^[:space:]]+)[[:space:]]+(.+)$ ]]; then
            keyseq="${match[1]}"; widget="${match[2]}"
        fi
        [[ -n "$keyseq" ]] && printf 'zsh\tkeybind\t%s\t%s\t%s\t%s\n' "$mode" "$keyseq" "$widget" ""
    done
}

# ── zsh: alias-engine commands (ae/lsae/newae/rmae/fae/eae + keybinds family) ──
_kbg_parse_zsh_aliasengine() {
    local entry name desc
    local -a entries=(
        "ae|show alias engine help"
        "newae <name> <cmd>|create a new alias"
        "rmae <name>|remove an alias"
        "lsae|list all aliases + keybind surfaces"
        "fae <pattern>|search aliases"
        "eae|edit the alias engine"
        "keybinds|search aliases + ghostty + custom binds"
        "keybinds-zellij|fuzzy search zellij keybinds"
        "keybinds-zsh|fuzzy search zsh keybinds"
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
    [[ $age -lt $_KBG_CACHE_TTL ]] || return 1
    # Stale the moment any source config changes — new aliases/binds
    # must show up immediately, not after the TTL.
    local entry cfg_path
    for entry in "${_KBG_SOURCES[@]}"; do
        cfg_path="${entry#*|}"; cfg_path="${cfg_path%%|*}"
        [[ -f "$cfg_path" ]] && [[ "$cfg_path" -nt "$_KBG_CACHE" ]] && return 1
    done
    for cfg_path in "${_KBG_ZSH_FILES[@]}"; do
        [[ -f "$cfg_path" ]] && [[ "$cfg_path" -nt "$_KBG_CACHE" ]] && return 1
    done
    # engine changes (parsers) stale the cache too — unquoted glob
    for cfg_path in "$_AE_ROOT"/lib/*.zsh(N) "$_AE_ROOT/aliasEngine.zsh"; do
        [[ -f "$cfg_path" ]] && [[ "$cfg_path" -nt "$_KBG_CACHE" ]] && return 1
    done
    return 0
}

_kbg_rebuild() {
    mkdir -p "$(dirname "$_KBG_CACHE")"
    for entry in "${_KBG_SOURCES[@]}"; do
        local label="${entry%%|*}"
        local rest="${entry#*|}"
        local cfg_path="${rest%%|*}"
        local parser="${rest#*|}"
        "$parser" "$cfg_path" 2>/dev/null
    done | sort -u > "$_KBG_CACHE"   # full-line dedupe: file + live layers overlap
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
