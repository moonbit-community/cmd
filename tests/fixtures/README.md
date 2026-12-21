# Compatibility Fixtures

The [case manifest](../cases/manifest.json) selects the per-command compatibility fixtures. Binary stdin and
file contents are hexadecimal so the repository can represent NUL bytes and
invalid UTF-8 without an implicit text conversion. The unified runner creates a
fresh candidate directory and upstream directory for every case; fixture files
must therefore use validated relative paths only.

The runner stages the profiles in `policy/` and their test input in a private
temporary workspace. Relative grants are scoped to that workspace. Policy tests
use pre-built Wasm artifacts or the selected published coordinates.
Public-network endpoints are not valid fixtures.

The rg packages own the [regex corpus](../../commands/rg/internal/regex/internal/testdata/fixtures/README.md)
and [ignore-file fixtures](../../commands/rg/internal/ignore/fixtures/).
CLI-level printer regressions live in the ordinary per-command case collection;
engine-specific drivers continue to run as Wasm package tests.
