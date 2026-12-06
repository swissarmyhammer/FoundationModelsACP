---
comments:
- actor: claude-code
  id: 01m96t5d5pvhmtgmjchff40tdx
  text: |-
    Done (2026-12-06). `swift test` passes.

    - Tool text 64 KiB: removed. All of the text is in the chunks.
    - Tool title 80 characters: removed. The view owns the width.
    - Kept updates (1024) and sessions (64): optional, nil (no limit) is the default. The router keeps an event only while no subscriber got it. The first subscriber of the other kind of stream gets the missed mark.
    - HTTP body 16 MiB: no limit by default. A host can give `maximumBodyBytes`.
    - Prompt 200 characters: kept, with D212 section 4.2 as the source, and a cut prompt ends with `…`. The coordinator asks the user if this number stays.
    - Terminal output that is not base64: `AccumulatedTerminal.undecodableOutputCount` counts it.
    - Terminal bytes in memory: a separate card, ^se7nb6a.

    Not in the list and not changed: the HTTP header limit of 64 KiB (`HTTPRequestParser.maximumHeaderBytes`). It has no named source. A larger header gets 431, so it is not silent.

    FoundationModelsACPClient does not compile with the optional limits until `ConnectionModel.swift` changes (lines 254, 269, 695).
  timestamp: 2026-12-06T23:13:58.454973+00:00
position_column: done
position_ordinal: cf80
title: Import limits with no source that make text not findable
---
## Why

Rule of the user (2026-12-06): no limit, size, count or timeout without a named source: a real constraint, a measurement, or a decision of the user. A read-only audit of 2026-12-06 found the numbers below. Each one loses or cuts data with no signal, or refuses a correct call. Confirm each fact in the code first. For each number choose one: remove it; read it from the thing that owns the limit (the context of the model, the input limit of the embedder, the operating system); or, if a limit must stay, say the source in the code and tell the caller when it applies (a mark, a count, a flag). Do not replace a number with another number. If the correct source needs a decision, ask the coordinator with the facts.

## What
- `Session/SessionSearchChunker.swift:137` `maximumToolTextLength = 64 * 1_024`: the text of a tool call past 64 KiB is never searched, with no signal. (The 2,000 character chunk is in the task 'one search item for each entry'.)
- `ACPImport/ImportTypes.swift:103` `maximumPromptLength = 200`: the first and last prompt of an external session are cut, and the external search matches only those fields.
- `ACPImport/ImportSupport.swift:10` `maximumTitleLength = 80`: a display width that the UI owns.
- `Connection/SessionUpdateSubscription.swift:84,87` 1024 updates and 64 sessions: ALL kept updates of a session are thrown away at the limit.
- `Transport/HTTPMessage.swift:169` 16 MiB: a larger request is refused; ACP gives no body limit.

## Done when

- No number of the list is in the code without a named source, and no cut or loss is silent; a test proves each case. #no-made-up-limits