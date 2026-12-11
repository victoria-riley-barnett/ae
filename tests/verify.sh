#!/bin/sh
# Black-box checks for ae. Run: sh tests/verify.sh
set -u

root=$(cd "$(dirname "$0")/.." && pwd)
ae="$root/ae"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

HOME="$tmp/home"
XDG_CONFIG_HOME="$HOME/.config"
AL_FILE="$tmp/aliases.txt"
export HOME XDG_CONFIG_HOME AL_FILE
mkdir -p "$HOME"
cp "$root/tests/fixtures/aliases.txt" "$AL_FILE"

fails=0
ok() { printf 'ok   %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; fails=$((fails + 1)); }
want() {
    case $3 in
        *"$2"*) ok "$1" ;;
        *) bad "$1"; printf '     want: %s\n     got:  %s\n' "$2" "$3" ;;
    esac
}
lacks() {
    case $3 in
        *"$2"*) bad "$1" ;;
        *) ok "$1" ;;
    esac
}
run() {
    out=$("$ae" "$@" 2>&1)
    code=$?
}

run info
want "info version" "ae 0.2.0" "$out"
want "info store" "$AL_FILE" "$out"

run
want "list has gs" "gs         git status -sb" "$out"
want "list has group" "git" "$out"
want "list puts notes after the body" "gs         git status -sb  # status, short" "$out"
lacks "list shows no tag" "nu: " "$out"

run status
want "search narrows" "gs" "$out"
lacks "search narrows" "rtail" "$out"

run --json
want "json rows" '"name":"gs"' "$out"
want "json order" '"name":"gs","body":"git status -sb","group":"git","notes":"status, short"' "$out"
lacks "json has no tag" '"tag"' "$out"
want "json starts" "[{" "$out"
if command -v nu >/dev/null 2>&1; then
    n=$("$ae" --json | nu --no-config-file --stdin -c 'from json | length' 2>/dev/null)
    want "nu reads the json" "7" "$n"
fi

run nosuchword
want "no match exits 2" "no alias matches" "$out"

run build
want "build bash" "wrote $tmp/aliases.bash" "$out"
want "build fish" "wrote $tmp/aliases.fish" "$out"
want "build nu" "wrote $tmp/aliases.nu" "$out"

bash_out=$(cat "$tmp/aliases.bash")
want "bash slot" 'gc() { git commit -m "$*"; }' "$bash_out"
want "bash plain" 'g() { git "$@"; }' "$bash_out"
want "sh tag lands in bash" 'rtail() { tail -n 40 "$1"; }' "$bash_out"
lacks "nu tag stays out of bash" "sz" "$bash_out"

fish_out=$(cat "$tmp/aliases.fish")
want "fish slot" 'git diff $argv[1]' "$fish_out"
lacks "fish drops nu tag" "du -sh" "$fish_out"

nu_out=$(cat "$tmp/aliases.nu")
want "nu env flag" 'def --env c [w0: string] { cd $w0 }' "$nu_out"
want "nu plain" 'def --wrapped g [...args: string] { git ...$args }' "$nu_out"
lacks "nu drops sh tag" "tail -n 40" "$nu_out"

if command -v bash >/dev/null 2>&1; then
    if bash --noprofile --norc -n "$tmp/aliases.bash" 2>/dev/null; then
        ok "bash accepts its build"
    else
        bad "bash accepts its build"
    fi
fi

run add zz echo hi
want "add" "added zz" "$out"
run zz
want "add shows in list" "zz         echo hi" "$out"
want "add rebuilds" "zz" "$(cat "$tmp/aliases.bash")"

run add zz echo hi
want "duplicate rejected" "exists" "$out"
want "duplicate exits 2" 2 "$code"

run add badhash 'echo hi # there'
want "bare hash rejected" "bare hash" "$out"

before=$(cat "$AL_FILE")
run add broken 'foo(('
want "broken body rejected" "was not saved" "$out"
want "broken body exits 2" 2 "$code"
[ "$before" = "$(cat "$AL_FILE")" ] && ok "store unchanged after reject" || bad "store unchanged after reject"

run rm zz
want "rm" "removed zz" "$out"
run rm zz
want "rm missing exits 2" 2 "$code"

run install -n --shells bash
want "dry run prints the line" "PROMPT_COMMAND=" "$out"
want "dry run prints the file" "$HOME/.bashrc" "$out"

run install --shells bash -y
want "install writes" "wrote   $HOME/.bashrc" "$out"
run install --shells bash -y
want "install is idempotent" "kept    $HOME/.bashrc" "$out"
[ "$(grep -c 'ae: aliases' "$HOME/.bashrc")" = 1 ] && ok "one marker" || bad "one marker"

run install -n --shells nu
want "dry nu line makes a table" "from json" "$out"

printf '\n%d failed\n' "$fails"
[ "$fails" = 0 ]
