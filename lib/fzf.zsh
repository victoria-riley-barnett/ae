# ── keybind-graph: fzf interface ──
# Source after parsers.zsh

# Engine root — set by aliasEngine.zsh; derived from own path if sourced alone.
: "${_AE_ROOT:=${${(%):-%x}:A:h:h}}"

# ── key rendering: zsh/ghostty keyseq → readable label + sort rank ──
# rank orders the search: super(⌘) first, then ctrl, alt, shift,
# special (arrows/f-keys), plain; alias rows sink to the bottom.
# Glyphs are control pictures — present in nerd-font patches, readable
# against the fzf highlight colors.
# ── keycap chips: each modifier + the key, colored, joined with +
# no background boxes (looked bad); colored glyphs + `ctrl` word, ` + ` join.
# (ctrl orange, alt blue, shift green, super purple, meta gray)
_kbg_render_chips() {   # $1=mods (space-separated tokens) $2=key → $_kbg_chips
    local mods="$1" key="$2" m fg esc=$'\e'   # $'\e' is the ESC byte;
                                # "\e" in double quotes stays literal backslash-e
    local -a chips
    for m in "${(s: :)mods}"; do   # (s: :) = space-split: `ctrl` + glyph tokens
        [[ -n "$m" ]] || continue # empty mods string splits to one empty elem
        case "$m" in
            ⌘) fg=141 ;; ctrl) fg=208 ;; ⌥) fg=75 ;; ⇧) fg=114 ;; ◆) fg=245 ;;
            *) fg=252 ;;
        esac
        chips+=("${esc}[38;5;${fg}m${m}${esc}[0m")
    done
    if [[ -n "$key" ]]; then
        chips+=("${esc}[38;5;252m${key}${esc}[0m")
    fi
    _kbg_chips="${(j: + :)chips}"   # join with " + "
}

_kbg_key_label() {
    local tok="$1" mods="" key="" rank=5
    tok="${tok#\"}"; tok="${tok%\"}"   # bindkey -L quotes the keyseq
    # ghostty word form: super+t / ctrl+shift+enter
    if [[ "$tok" == *"+"* && "$tok" != ^* && "$tok" != \\M-* ]]; then
        local part
        for part in "${(@s:+:)tok}"; do
            case "$part" in
                super)  mods+="⌘ "; rank=0 ;;
                ctrl|control) mods+="ctrl "; (( rank > 1 )) && rank=1 ;;
                alt|option)   mods+="⌥ "; (( rank > 2 )) && rank=2 ;;
                shift)  mods+="⇧ "; (( rank > 3 )) && rank=3 ;;
                meta)   mods+="◆ "; (( rank > 4 )) && rank=4 ;;
                enter)  key="⏎" ;;
                space)  key="␣" ;;
                tab)    key="⇥" ;;
                backspace) key="⌫" ;;
                delete) key="⌦" ;;
                up)    key="↑"; rank=6 ;;
                down)  key="↓"; rank=6 ;;
                left)  key="←"; rank=6 ;;
                right) key="→"; rank=6 ;;
                *) key="${part:u}" ;;
            esac
        done
        _kbg_render_chips "$mods" "$key"; _kbg_rank=$rank
        return 0
    fi
    if [[ "$tok" == \\M-* ]]; then
        mods="⌥ "; rank=2
        tok="${tok#\\M-}"
    fi
    case "$tok" in
        '^['*)
            local rest="${tok:2}"   # offset, not ${tok#^[}: `^[` is an invalid
                                    # glob pattern under extendedglob
            if [[ "$rest" == '['* ]]; then
                local csi="${rest:1}"   # drop `[` — same extendedglob rationale
                # kitty protocol: ^[[<key>;<mods>u
                if [[ "$csi" == *u ]]; then
                    local num="${csi%u}" kc mm
                    local -a kp
                    kp=("${(@s:;:)num}")
                    kc="${kp[1]}"; mm="${kp[2]:-0}"
                    (( mm & 8 )) && { mods+="⌘ "; rank=0 }
                    (( mm & 4 )) && { mods+="ctrl "; (( rank > 1 )) && rank=1 }
                    (( mm & 2 )) && { mods+="⌥ "; (( rank > 2 )) && rank=2 }
                    (( mm & 1 )) && { mods+="⇧ "; (( rank > 3 )) && rank=3 }
                    [[ "$kc" =~ ^[0-9]+$ ]] && key="${(#)kc}" || key="$kc"
                    _kbg_render_chips "$mods" "$key"; _kbg_rank=$rank
                    return 0
                fi
                case "$csi" in
                    'A') key="↑"; rank=6 ;;  'B') key="↓"; rank=6 ;;
                    'C') key="→"; rank=6 ;;  'D') key="←"; rank=6 ;;
                    'H') key="⇱"; rank=6 ;;  'F') key="⇲"; rank=6 ;;
                    'Z') mods="⇧ "; key="⇥"; rank=3 ;;
                    '1~') key="⇱"; rank=6 ;; '2~') key="Ins"; rank=6 ;;
                    '3~') key="⌦"; rank=6 ;; '4~') key="⇲"; rank=6 ;;
                    '5~') key="⇞"; rank=6 ;; '6~') key="⇟"; rank=6 ;;
                    '7~') key="⇱"; rank=6 ;; '8~') key="⇲"; rank=6 ;;
                    '11~') key="F1"; rank=6 ;;  '12~') key="F2"; rank=6 ;;
                    '13~') key="F3"; rank=6 ;;  '14~') key="F4"; rank=6 ;;
                    '15~') key="F5"; rank=6 ;;  '17~') key="F6"; rank=6 ;;
                    '18~') key="F7"; rank=6 ;;  '19~') key="F8"; rank=6 ;;
                    '20~') key="F9"; rank=6 ;;  '21~') key="F10"; rank=6 ;;
                    '23~') key="F11"; rank=6 ;; '24~') key="F12"; rank=6 ;;
                    '200~') key="[Paste]"; rank=6 ;;
                    *)
                        # ^[[<num>;<mod><letter> — modified arrows etc
                        # regex in a var: a bare `;` inside [[ =~ ]] breaks the tokenizer
                        local csi_re='^([0-9]+);([0-9]+)([A-Za-z])$'
                        if [[ "$csi" =~ $csi_re ]]; then
                            local mm2="${match[2]}" ch="${match[3]}"
                            (( mm2 & 8 )) && mods+="⌘ "
                            (( mm2 & 4 )) && { mods+="ctrl "; (( rank > 1 )) && rank=1 }
                            (( mm2 & 2 )) && { mods+="⌥ "; (( rank > 2 )) && rank=2 }
                            (( mm2 & 1 )) && { mods+="⇧ "; (( rank > 3 )) && rank=3 }
                            case "$ch" in
                                A) key="↑"; rank=6 ;; B) key="↓"; rank=6 ;;
                                C) key="→"; rank=6 ;; D) key="←"; rank=6 ;;
                                H) key="⇱"; rank=6 ;; F) key="⇲"; rank=6 ;;
                                *) key="$ch" ;;
                            esac
                        else
                            key="$csi"
                        fi
                        ;;
                esac
            else
                # ^[X → alt chord (esc + key); bare ^[ is ESC itself
                if [[ -z "$rest" ]]; then
                    key="⎋"
                elif [[ "$rest" == O[A-F] || "$rest" == O[H] ]]; then
                    # SS3 encoding of the same arrows/home/end (^[OA == ^[[A)
                    case "$rest" in
                        OA) key="↑"; rank=6 ;; OB) key="↓"; rank=6 ;;
                        OC) key="→"; rank=6 ;; OD) key="←"; rank=6 ;;
                        OH) key="⇱"; rank=6 ;; OF) key="⇲"; rank=6 ;;
                    esac
                else
                    mods="⌥ "; rank=2
                    key="${rest:u}"
                fi
            fi
            ;;
        '^?') key="⌫"; rank=1 ;;
        '^@') mods="ctrl "; key="@"; rank=1 ;;
        '^I') key="⇥"; rank=1 ;;
        '^M'|'^J') key="⏎"; rank=1 ;;
        '^H') key="⌫"; rank=1 ;;
        ' '*) key="␣" ;;
        '^'*) mods="ctrl "; key="${tok#^}"; rank=1 ;;
        *) key="$tok" ;;
    esac
    _kbg_render_chips "$mods" "$key"; _kbg_rank=$rank
}

# ── keybinds search data: aliases + ghostty + custom binds only ──
# zellij/functions/help stay in the cache (kbg_what, keybinds-zellij),
# but the main search is scoped to what you actually type or press.
# Emits 4 cols: TYPE\tLABEL\tACTION\tRANK — fzf shows 2,3; sort uses 4.
kbg_keybinds_data() {
    kbg_all | while IFS=$'\t' read -r src ctx mode keys action desc; do
        case "$src:$ctx" in
            zsh:alias)
                printf 'alias\t%s\t%s\t90\n' "$keys" "$action"
                ;;
            zsh:keybind)
                _kbg_key_label "$keys"
                printf 'bind\t%s\t%s (%s)\t%s\n' \
                    "$_kbg_chips" "$action" "$mode" "$_kbg_rank"
                ;;
            ghostty:*)
                _kbg_key_label "$keys"
                printf 'ghostty\t%s\t%s\t%s\n' "$_kbg_chips" "$action" "$_kbg_rank"
                ;;
        esac
    done | sort -t$'\t' -k4,4n -k2,2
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
        --ansi \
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
        source "${_AE_ROOT}/aliasEngine.zsh" 2>/dev/null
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
