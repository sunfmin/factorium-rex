# 0004: `worktree remove` keeps uncommitted work unless forced

## Context

On 2026-12-14 a factorium worker ran `factorium-rex worktree remove` on a worktree holding 11 uncommitted files (6 new, 5 modified), believing a `git commit` had run that git had refused; `worktree remove` answered `{"ok": true}` and the files were lost.

## Decision

`worktree remove` refuses a worktree whose `git status --porcelain` is not empty with a `dirty` refusal (exit 3) naming each file, and keeps the worktree, its terminals and its meta record; `--force` removes it anyway.

A path already gone is not read, so a remove that finishes an earlier removal goes on; a `git status` that fails is refused as `backend`, as what it holds cannot be read.

## Consequences

- A caller that means to discard a worktree's changes passes `--force`.
