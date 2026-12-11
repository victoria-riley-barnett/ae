#!/bin/sh
# ae installer: fetch the ae script, then run setup.
#
#   curl -fsSL https://raw.githubusercontent.com/victoria-riley-barnett/ae/main/install.sh | sh
#
# Environment:
#   AE_BIN_DIR    where the ae command goes     (default: ~/.local/bin)
#   AE_REPO       owner/repo on GitHub          (default: victoria-riley-barnett/ae)
#   AE_REF        branch or tag                 (default: main)
#   AE_URL        full URL of ae, overrides AE_REPO and AE_REF
#   AE_SKIP_SETUP when set, do not run `ae install`
set -eu

BIN=${AE_BIN_DIR:-$HOME/.local/bin}
REPO=${AE_REPO:-victoria-riley-barnett/ae}
REF=${AE_REF:-main}
BASE=${AE_BASE_URL:-https://raw.githubusercontent.com/$REPO/$REF}
URL=${AE_URL:-$BASE/ae}

say() { printf 'ae: %s\n' "$*"; }
die() {
    printf 'ae: %s\n' "$*" >&2
    exit 1
}
need() { command -v "$1" >/dev/null 2>&1; }

get() {
    if need curl; then
        curl -fsSL "$1" -o "$2"
    elif need wget; then
        wget -qO "$2" "$1"
    else
        die "curl or wget is required"
    fi
}

mkdir -p "$BIN" || die "cannot create $BIN"
trap 'rm -f "$BIN/.ae.new.$$"' EXIT INT TERM

get "$URL" "$BIN/.ae.new.$$" || die "could not download $URL"
chmod +x "$BIN/.ae.new.$$"
mv -f "$BIN/.ae.new.$$" "$BIN/ae" || die "cannot write $BIN/ae"
trap - EXIT INT TERM
say "installed $BIN/ae"

case ":$PATH:" in
    *":$BIN:"*) ;;
    *)
        say "$BIN is not in PATH. Add it, for example:"
        say "  export PATH=\"$BIN:\$PATH\""
        ;;
esac

if [ -n "${AE_SKIP_SETUP:-}" ]; then
    say "setup is skipped. Run: $BIN/ae install"
    exit 0
fi

# The pipe that carried this script is stdin, so the prompt needs the terminal.
if [ -r /dev/tty ]; then
    "$BIN/ae" install < /dev/tty || die "setup failed. Run: $BIN/ae install"
    exit 0
fi

say "no terminal here, so the shell setup waits. Run: $BIN/ae install"
