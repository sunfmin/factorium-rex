# 0003: Atomic UTF-8 terminal delivery

## Context

Multi-kilobyte or multi-line messages containing multibyte UTF-8 characters can exceed macOS's 1022-byte PTY read buffer or trigger early line submission when passed as raw CLI arguments to `rex send`. TUI agents also enable DEC mode 2004 bracketed paste and report state via OSC 7501 (`core/core.mbt`, `service/service.mbt`).

## Decision

`terminal send` and `terminal deliver` stream payloads to `rex send` over stdin in UTF-8-safe chunks of at most 500 bytes (minimum 10 bytes), keeping multibyte characters and escape markers intact across chunks so two coalesced writes stay under the 1022-byte PTY buffer.

Before chunking, `factorium-rex` checks Rex's `modes` block method for DEC mode 2004 (`bracketed_paste`). When mode 2004 is enabled, every payload strips embedded `\x1b[201~` sequences and wraps the text in `\x1b[200~` and `\x1b[201~`; when mode 2004 is unset or the query fails, it sends unbracketed chunks. `terminal press` sends raw keys without bracketing or Enter.

After writing all chunks, `terminal send` and `terminal deliver` always pause briefly (80 ms) before sending `rex send-key enter` so the TUI ingests the complete paste first.

For `terminal deliver`, an optional `--interrupt` key is sent raw before the payload while settling briefly for OSC 7501 `idle`. After Enter, `factorium-rex` polls OSC 7501 `program_status` (preferring the root record): observing `working` within 1000 ms returns `"submitted"`, and otherwise it returns `"queued"` for `factorium` to verify through the harness session file.

## Consequences

- Large UTF-8 prompts arrive as one atomic paste without PTY truncation, split code points, or bracketed-paste breakout.
- OSC 7501-aware agents confirm submission immediately while non-OSC-7501 harnesses degrade cleanly to the fallback delivery state.
