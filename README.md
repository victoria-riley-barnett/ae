# ae

Aliases in one plain-text file, rendered for bash, zsh, fish, and nushell.
Each shell checks its own build.

```sh
curl -fsSL https://raw.githubusercontent.com/victoria-riley-barnett/ae/main/install.sh | sh
```

Then run `ae`. The tool explains itself: `ae help` lists the commands, the
store, and the builds; `ae help COMMAND` shows the flags of one command; the
store carries its own groups and doc lines, and `ae doc` prints them.

Requires nushell.

Tests: `nu tests/verify.nu`. They read `tests/fixtures/aliases.txt` and write
only to a temporary directory. The store lives outside the repo; `ae path`
prints it.
