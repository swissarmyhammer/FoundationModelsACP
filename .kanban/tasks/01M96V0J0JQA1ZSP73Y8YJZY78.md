---
assignees:
- claude-code
position_column: done
position_ordinal: d180
title: 'Numbers with no source: tracestate, the excerpt of a malformed line, the waits of acp-conformance'
---
## Why

Rule of the user (2026-12-06): no limit, size, count or timeout without a named source.

## What

- `TraceContextMeta.maximumTracestateLength = 512` drops a longer `tracestate` completely. W3C Trace Context, section 3.3.1.5: "Vendors SHOULD propagate at least 512 characters of a combined header." This is a minimum. Remove the drop. The real maximum is in the section about the list: "There can be a maximum of 32 list-members in a list." For a longer list, use the rule of section 3.3.1.5: remove whole entries, first the entries longer than 128 characters, then from the end.
- `NDJSONCodec.decode`: the excerpt of a line that is not JSON marks the cut and gives the full byte count. The 256 is the size of a log excerpt with no measurement.
- `ACPConformance`: no default timeout and no default quiet time. Each wait ends at a signal of the protocol, or when the agent closes the connection. `--timeout` and `--quiet` stay options of the person.
- The read sizes stay (`DescriptorIO`, `HTTPServerTransport`, `SessionUpdateBatches`). Each one says that it is the size of one read and cuts nothing.

## The signals of acp-conformance

- A turn and a cancel: the `idle` state update of the session.
- The interrupted turn: `running` of a child session, or the `idle` of the prompted session.
- A resume: the response of `session/resume`. The agent sends the replay and the current state before it.

## Tests

- A `tracestate` longer than 512 characters with at most 32 members stays the same.
- A list with more than 32 members loses whole entries in the order of the W3C text.
- A long malformed line has the mark and the byte count. A short one has no mark.
- The runner completes with no timeout and no quiet time, also when the agent ends in a turn.