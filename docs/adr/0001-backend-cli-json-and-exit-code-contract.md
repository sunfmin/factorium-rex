# 0001: Backend CLI JSON and exit-code contract

## Context

`factorium` delegates git worktree and terminal lifecycle operations to an external backend executable defined by `factorium`'s backend CLI contract (decision 0070 in `factorium`). `factorium-rex` implements that contract over `git` and `rex` in `core/core.mbt`, `core/json.mbt`, `cmd/main/main.mbt`, and `output/output.mbt`.

## Decision

Every operational command prints a single untagged JSON object on stdout and derives its exit code from `Answer::exit_code`: 0 on success, 2 on a `usage` refusal, 1 on a `backend` refusal, and 3 on a `dirty` refusal.

A refusal emits `{"error", "faults"}` where each fault names its `code` (`usage`, `backend` or `dirty`), `message`, and `fix`.

`ExitCode::new` requires codes in `0..=125` (checked by `moon prove`), so backend exit codes never collide with shell or signal codes (`126+`).

Every `Answer` variant serializes as a flat JSON object without a type tag, round-trips through `FromJson`, and rejects malformed objects or unknown refusal codes.

Only `--help`, `help`, and `--version` write non-JSON text on stdout, exiting 0.

## Consequences

- `factorium` parses stdout uniformly across all verbs and branches on exit code without scraping stderr.
- Adding a command verb or `Refusal` variant updates `core/core.mbt`, `core/json.mbt`, and `cmd/main/main.mbt` together so the wire contract and manual stay in sync.
