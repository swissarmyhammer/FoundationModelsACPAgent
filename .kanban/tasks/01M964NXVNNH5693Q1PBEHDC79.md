---
position_column: todo
position_ordinal: '9380'
title: '`marketplaceId` on a profile'
---
A profile that comes from a marketplace has the field `marketplaceId`, the id of that marketplace; it is null for a local profile. The contract gives this field to each item, and no task of this board added it to a profile.

- [ ] `Profile.marketplaceId` in the `models` endpoint.
- [ ] `show profile` and `list profiles` of the tool give the same field.
- [ ] Tests, docs and the schema fixture.

## Context

This task is a part of the catalog contract work (TestudoApp `features/catalog-contract.md`, section "The item"; D249, D251). Do it after ^007cmva. It needs the profile layer of FoundationModelsMarketplaces only when the id is not known here today.

#tool-consistency