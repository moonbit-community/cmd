///|
pub(all) enum OrderCheck {
  Always
  AfterUnpaired
  Never
}

///|
pub fn OrderCheck::from_args(parsed : @args.ParsedArgs) -> OrderCheck {
  match parsed.last_occurrence(["check-order", "nocheck-order"]) {
    Some("nocheck-order") => Never
    Some(_) => Always
    None => AfterUnpaired
  }
}

///|
pub fn OrderCheck::active(self : OrderCheck, unpaired : Bool) -> Bool {
  self is Always || (self is AfterUnpaired && unpaired)
}

///|
/// The caller rejects two standard inputs before opening either operand.
pub async fn[T] with_inputs(
  left : String,
  right : String,
  compare : async (&@io.BinaryReader, &@io.BinaryReader) -> T,
) -> T {
  if left == "-" {
    let file = @fs.open(right, mode=ReadOnly)
    defer file.close()
    compare(@stdio.stdin, file)
  } else {
    let first = @fs.open(left, mode=ReadOnly)
    defer first.close()
    if right == "-" {
      compare(first, @stdio.stdin)
    } else {
      let second = @fs.open(right, mode=ReadOnly)
      defer second.close()
      compare(first, second)
    }
  }
}
