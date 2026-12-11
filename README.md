# factorium-rex

Rex server workspace and terminal backend for `factorium`: manages git worktrees and Rex sessions/windows/blocks behind the factorium backend CLI contract.

## Install

```sh
brew install sunfmin/tap/factorium-rex
```

## Use

```sh
factorium-rex doctor
factorium-rex --help
```

Set `FACTORIUM_REX_SERVER` (or `$XDG_CONFIG_HOME/factorium-rex/server`) to connect to a non-default Rex server (`rex -S <server>`).
