# Optional pre-commit check

Run `git config core.hooksPath .githooks` from the repository root to opt in.
The hook runs `moon check --deny-warn` on the working tree with the current
MoonBit environment. Unstaged edits can affect the result.

Use the [shared validation entry](../tests/README.md) for generated inputs,
package tests and command behavior.
