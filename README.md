# ae

Aliases in one plain-text file, rendered for bash, zsh, fish, and nushell.
Each shell checks its own build.

```sh
curl -fsSL https://raw.githubusercontent.com/victoria-riley-barnett/ae/main/install.sh | sh
```

Run `ae`. `ae help` lists the commands; `ae help COMMAND` shows the flags of
one. Groups and doc lines live in the store; `ae doc` prints them.

Requires nushell.

Tests: `nu tests/verify.nu`. It reads `tests/fixtures/aliases.txt` and writes
only to a temporary directory. Your store stays outside the repo; `ae path`
prints its location.
