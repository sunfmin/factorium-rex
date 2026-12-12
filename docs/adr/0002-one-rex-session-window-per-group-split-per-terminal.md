# 0002: One Rex session, window per group, and split per terminal

## Context

Creating one Rex session per checkout fragments the workspace and forces users to switch sessions. Inside one shared session, `factorium-rex` must keep long-lived worker terminals (`terminal open`), transient command runs (`terminal run`), and user-opened panes cleanly separated (`core/core.mbt`, `service/service.mbt`, `service/proc.c`).

## Decision

`factorium-rex` manages at most one Rex session per host, labelled `factorium`.

Every `--group` maps to one window inside `factorium`: `factorium:<name>` selects window `<name>`, while `factorium`, empty, or omitted selects `watch`. Opening a terminal creates a new non-focused window when that window is absent, or splits the largest tiled block by area in that window while alternating `right` and `below` from the layout's horizontal-versus-vertical split balance.

Worker terminals opened by `terminal open` write records under `.terminals/*.json`. `terminal list` and `worktree clear` act only on those records, drop dead records whose block is no longer in Rex, ignore user-opened blocks, and never delete the `factorium` session.

Transient `terminal run` blocks always open with `--keep-open`, emit OSC 7501 `working` via `run_shell_wrapper`, record their block handle and owning PID in `.runs/*`, and stay excluded from `terminal list`.

Every `terminal run` closes its block and removes its `.runs/*` marker on exit, timeout, `SIGTERM`, `SIGINT`, or `SIGHUP`, and both `terminal list` and `terminal run` sweep stale `.runs/*` markers whose PID is missing or no longer alive.

## Consequences

- All `factorium` terminals on a host live in one Rex session grouped by checkout window, while user panes in the same session stay untouched.
- Disk state under the worktrees root (`.terminals/*.json` and `.runs/*`) defines ownership explicitly and enables deterministic stale-run cleanup after unexpected process exits.
