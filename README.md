# alias engine
cross-shell aliases in one plain-text file for bash, zsh, fish, and nushell. Useful if you can't stay put!

## Install
```sh
curl -fsSL https://raw.githubusercontent.com/victoria-riley-barnett/ae/main/install.sh | sh
```

## Usage
```
`ae [pattern]`
`ae add NAME BODY...`   add alias
`ae rm NAME`            remove alias
`ae edit`               edit aliases in $EDITOR
`ae build [SHELL...]`   write the build for each shell
`ae install [-n]`       hook the shells you pick
`ae info`               version, store, and builds
```
