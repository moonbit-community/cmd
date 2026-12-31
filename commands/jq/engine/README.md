# jq engine

Compile a jq-compatible filter and apply it to supplied JSON values without I/O.

## Usage

Import `cli/jq/engine` as `@engine` and `moonbitlang/core/json` as `@json`.

```moonbit
let filter = @engine.compile(".name")
let results = filter.apply(@json.parse("{\"name\":\"Moon\"}"))
assert_eq(results, [@json.parse("\"Moon\"")])
```

## Public API

| API | Purpose |
| --- | --- |
| `compile(source)` | Validate lexical references and return an opaque, reusable `Filter`. |
| `Filter::apply(value)` | Start a fresh scope and return all results on success. |

## Notes

- Errors raise instead of returning a partial result array. A compiled filter
  can be reused across values without carrying bindings between applications.
- Use `@json.parse(text, preserve_number_repr=true)` to retain decimal input
  precision for comparison. Values without a decimal representation and
  arithmetic results use binary64.
- The engine rejects module imports. Requests for more input, input metadata
  or module metadata fail when evaluated. The [jq command](../README.md)
  supplies its own module loader and shared input cursor.
- See the [public signatures](pkg.generated.mbti) and the
  [language and numeric limits](../../../docs/compatibility.md#data-and-encoding).
