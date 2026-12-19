# Regex corpus

`regex_corpus.jsonl` comes from the regex crate's MIT/Apache-2.0 test corpus
via the [pinned rg import](../../../../../../../docs/upstream-baselines.md).
The [test adapter](../load.mbt) reads one case per line from the `cli/rg`
module directory. Input bytes are hexadecimal. Optional values use `null`
or a one-element array, so absent captures remain distinct from empty matches.

The 751 original names represent 726 distinct cases and 25 aliases. Grouping
includes flags, bounds, captures, input bytes, dialects and each engine's
exclusions. A failure reports every name in the group.

| Engine | Matches | Rejected patterns | Excluded |
| --- | ---: | ---: | ---: |
| PikeVM | 701 | 5 | 20 |
| Lazy DFA | 701 | 5 | 20 |
| Meta regex | 675 | 5 | 46 |

The drivers check compilation before matching. Exclusions include regex-lite,
custom line terminators and anchored meta searches. The lazy DFA reports VM
fallbacks and capture replays separately.
