# Glossary

Terms used across `factorium-rex` code, help text, and architecture decisions.

- **backend CLI**: The standalone JSON-on-stdout and exit-code CLI contract that `factorium-rex` implements for `factorium` to manage git worktrees and terminals without coupling `factorium` to Rex internals.
- **group**: The optional `--group` argument to `terminal open` and `terminal run` that selects a `window` in the `factorium` Rex session: `factorium:<name>` maps to window `<name>`, and `factorium`, empty, or omitted maps to `watch`.
- **handle**: The opaque Rex block ID returned by `terminal open` and passed via `--handle` to `terminal ready`, `send`, `press`, `deliver`, `screen`, and `close`.
- **meta record**: A JSON file under `.meta` in the worktrees root storing a managed worktree's `path`, source `repo`, display `name`, and `comment`, keyed by sanitized path slug, kept until `worktree remove` even when the worktree is missing from disk.
- **OSC 7501 program_status**: The terminal escape sequence (`OSC 7501`) and Rex `program_status` block method reporting a program's root state (such as `idle` or `working`), queried by `terminal ready`, `terminal deliver`, and `terminal press`, and emitted by `terminal run`'s shell wrapper.
- **refusal**: A structured error answer (`{"error", "faults"}`) written to stdout when a command cannot proceed, carrying faults with code `usage` (exit 2), `backend` (exit 1) or `dirty` (exit 3), a message, and a fix.
- **Rex server**: The Rex daemon targeted by `rex` subcommands, optionally selected with `-S <server>` from `FACTORIUM_REX_SERVER` or `$XDG_CONFIG_HOME/factorium-rex/server` (`$HOME/.config/factorium-rex/server`).
- **run block**: A transient non-focused Rex block opened by `terminal run` with `--keep-open` and tracked by a `run marker` under `.runs`, excluded from `terminal list` and closed on exit, timeout, termination signal, or stale-run sweep.
- **run marker**: A transient file under `.runs` in the worktrees root storing a `run block`'s `handle` and owning process `pid`, removed when the block closes or swept when its owning process is no longer alive.
- **split**: A Rex terminal pane added to an existing `window` by splitting its largest tiled block by area, alternating `right` (horizontal) and `below` (vertical) to keep panes balanced.
- **terminal record**: A JSON file under `.terminals` in the worktrees root storing a `worker terminal`'s `handle` and `title`, used by `terminal list` and `worktree clear` so `factorium-rex` ignores user-opened blocks.
- **window**: A Rex window inside the host's single `factorium` session, created one per `group` (such as a checkout name or `watch`), holding tiled splits for that group's terminals.
- **worker terminal**: A long-lived non-focused Rex block opened by `terminal open`, tracked by a `terminal record` under `.terminals`, and reported by `terminal list` until closed or gone from Rex.
- **worktrees root**: The directory holding managed git worktrees and state subdirectories (`.meta`, `.terminals`, `.runs`), set by `FACTORIUM_REX_WORKTREES` and defaulting to `$XDG_DATA_HOME/factorium-rex/worktrees`, `$HOME/.local/share/factorium-rex/worktrees`, or `/tmp/factorium-rex/worktrees`.
