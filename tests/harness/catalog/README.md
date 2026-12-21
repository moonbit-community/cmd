# Test catalog validation

This package validates `tests/cases/index.json` (schema 3) and
`tests/release/policy.json` (schema 1). The former owns stable case IDs,
aliases, executable bindings and platform applicability. The latter owns
package coordinates, releasability, supported options and release selections;
versions come from each command's `moon.mod`. The policy must cover the command
catalog with matching eligibility. Each releasable command selects at least one case.

Validation resolves case IDs, aliases and qualified behavior IDs in one lookup
table. The current manifest and index must agree on case and scenario ownership,
platforms and aliases. A case with an explicit rejection expectation requires
boundary status. Qualified `case:` aliases preserve benchmark references.
Release policy can select an old ID, but selecting both IDs for one case fails.
Frozen published expectations and diagnostic subsets remain independent.

The driver validates the registry and actual assertion routes before platform
filtering. Moon discovers package tests directly.
Duplicate-stimulus checks preserve argument order, input bytes, fixtures,
environment and timing. Consolidation must preserve original assertions,
aliases and oracle routes.

Direct assertions and original corpus expectations establish the finite scope.
Index membership, labels and differential equality alone do not establish
local contract coverage or upstream parity.
