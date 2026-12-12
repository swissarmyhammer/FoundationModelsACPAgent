---
comments:
- actor: wballard
  id: 01m9n2j9w28e8sgtrp6qpjgzhv
  text: The Router concurrent-call fix is in the app head security/app-gate2 a26cddbe (Router 16f49b4f with Extras 39c8b1e4) and on main (Router 7c8dceb5). Closed by the board sweep of 2026-12-12.
  timestamp: 2026-12-12T12:10:11.714869+00:00
position_column: done
position_ordinal: ffffffffff8280
title: 'App pin after the GO: Router concurrent-call fix (^at2bn8f) with Extras graphql-arguments-app 415b8a38'
---
Router backport step (2) on backport/at2bn8f-on-85cebf4a (on 977d01d6) with Extras graphql-arguments-app 415b8a38; Router sends the head after a full run on our app-line pins (/tmp/sah-shared/acpagent-app-line-Package.resolved: refresh it with the GO pins first). Router main: 2d8ea22e (Extras aa2d5996). Hook rules must decide on the arguments, never on the call id. The endpoint rewrites the query after the hook reads it: our rules match no names in raw text (checked).