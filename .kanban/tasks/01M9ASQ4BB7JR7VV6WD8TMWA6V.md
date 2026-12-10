---
comments:
- actor: claude-code
  id: 01m9g0jpm1878gba8ac2schf84
  text: 'Closed 2026-12-10: folded into 06mh1cz (agreed by the coordinator and ACPAgent; no optional step). The removal is on branch step5-one-endpoint at 8d1993f.'
  timestamp: 2026-12-10T12:59:15.457264+00:00
position_column: done
position_ordinal: d580
title: 'One endpoint sah: remove the endpoint name field after the app moved (HELD)'
---
Second step of the card 'One endpoint sah: optional endpoint name ...'. After the app (TestudoApp) and the host have moved to the one endpoint `sah`, remove ExecuteRequest.endpoint and SubscribeRequest.endpoint (the optional form is for one step only). HELD until the coordinator releases it. #feature