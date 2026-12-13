///|
// Adapted from MoonJQ 0.2.0 for local ownership and current syntax.
// See ../../THIRD_PARTY_NOTICES.md for source and license information.

///|
/// Lexing error handling
test "lex: error - unterminated string" {
  try @parser.lex("\"hello") catch {
    UnterminatedString(_) => debug_inspect(true, content="true")
    _ => fail("expected UnterminatedString error")
  } noraise {
    _ => fail("expected UnterminatedString error")
  }
}

///|
test "lex: error - invalid escape" {
  try @parser.lex("\"hello\\x\"") catch {
    InvalidEscape(_, _) => debug_inspect(true, content="true")
    _ => fail("expected InvalidEscape error")
  } noraise {
    _ => fail("expected InvalidEscape error")
  }
}

///|
test "a bare format marker is distinct from a named format" {
  assert_true(@parser.lex("@ @json") is [TAt, TFormat("json"), TEof])
}

///|
test "lex: error - short unicode escape" {
  try @parser.lex("\"\\u12\"") catch {
    InvalidEscape(_, _) => ()
    _ => fail("expected InvalidEscape error")
  } noraise {
    _ => fail("expected InvalidEscape error")
  }
}
