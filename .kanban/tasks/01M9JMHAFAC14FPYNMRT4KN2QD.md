---
comments:
- actor: wballard
  id: 01m9jmhyqcdj8gs8hqa3vp3dvm
  text: 'Coordinator 2026-12-11: Multitool also has kytx9nr (an edit''s match/no-match tells content) not on the app line. Multitool fixes both on main, then one app branch from d9c72594. Take it with Extras gate-defaults-app and Router''s backport in ONE follow-up head with filtered suites. A test of the trash leak on 66b57dfa is in work (security/app-trash-read).'
  timestamp: 2026-12-11T13:26:51.372282+00:00
- actor: wballard
  id: 01m9jn3zape76e5x2f7n63pwgt
  text: 'TESTED 2026-12-11: NO LEAK on our routes at 66b57dfa (graphql, tools.graphql, tunnel; folder and blanket rules): the returned File read is checked with the original path. Proof test: security/app-trash-read 78d18285. Not tested: a trash selecting only id and the client''s diff update (goes to the person''s client, not the model). So no urgent pin for this one.'
  timestamp: 2026-12-11T13:36:41.814291+00:00
- actor: wballard
  id: 01m9n2jc9mv9m3xexh0p256fdf
  text: 'Tested: the trash read leak does not run on our routes (TrashReadRuleTests, 78d18285); Multitool''s fix is in the app head a26cddbe (Multitool f15be0cb) and on main (Multitool 6ac8c8e9). Closed by the board sweep of 2026-12-12.'
  timestamp: 2026-12-12T12:10:14.196901+00:00
position_column: done
position_ordinal: ffffffffff8380
title: 'App pin after the GO: Multitool fix of files trash returning a read-denied file''s text'
---
Multitool card gz3trpd, on our released app pin d9c72594: GraphQL mutation { files { trash(input: {id}) { text size } } } returns the full text of a file that a read rule denies, because the returned File points into the Trash (FilesGraphMutations.swift:291-304). A blanket read-file rule stops it; a folder deny rule does not under field checks. Multitool sends an app-line id; pin it, run the Files/Gate suites, send TestudoApp the new head.