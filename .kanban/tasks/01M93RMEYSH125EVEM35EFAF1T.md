---
position_column: done
position_ordinal: d080
title: SAH.RuleDenial carries the id of its rule check (checkId)
---
## Why
TestudoApp card APP-11 (^2d513jz): the inspector of a rule denial shows the rule check record. Today `SAH.RuleDenial` (`Sources/FoundationModelsACP/SAH/SAHMeta.swift`, meta key `sah/ruleDenial`) has no check id. A client cannot name the `RuleCheckRecord` of the denial. The rules endpoint `check(id:)` exists (RULES-18).

## Change
- [ ] Add `public var checkId: String?` to `SAH.RuleDenial`. It is the `RuleCheckRecord.id` of the check that gave the denial, or `nil` when no record exists.
- [ ] Add `checkId: String? = nil` to the init. Existing callers do not change.
- [ ] Encoding: the key `checkId` is absent when the value is `nil`. A payload with no `checkId` decodes with `nil`.
- [ ] Unit tests: round trip with and without `checkId`; decode of an old payload.
- [ ] `swift build --build-tests` has zero warnings. `swift test` is green.

## Consumer
FoundationModelsACPAgent fills the field from `RuleCheckRecord.id` in the ACPA-2 relay.