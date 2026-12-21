///|
fn switch_message(reverse : Bool) -> String {
  if reverse {
    "Ignoring -R.\n"
  } else {
    "Assuming -R.\n"
  }
}

///|
fn skip_message(reverse : Bool, forward : Bool, quiet : Bool) -> String {
  if forward {
    return "Skipping patch.\n"
  }
  // Match the default answers when there is no interactive terminal.
  (if reverse { "Ignore -R?" } else { "Assume -R?" }) +
  " [n] \nApply anyway? [n] \n" +
  (if quiet { "" } else { "Skipping patch.\n" })
}

///|
#derive(Eq)
priv enum Verbosity {
  Quiet
  Normal
  Verbose
}

///|
async fn report_hunks(
  diagnostic : @stdio.Output,
  result : @hunks.AppliedPatch,
  verbosity : Verbosity,
) -> (Int32, Bool) {
  let mut rejected = 0
  let mut mismatch = result.direction == Opposite
  for number, outcome in result.results {
    match outcome {
      Rejected(position~, different_endings~, ..) => {
        rejected += 1
        if verbosity != Quiet && result.direction != Skipped {
          let reason = if different_endings {
            " (different line endings)"
          } else {
            ""
          }
          diagnostic.text.write(
            "Hunk #\{number + 1} FAILED at \{position}\{reason}.\n",
          )
        }
      }
      Applied(position~, offset~, fuzz~) => {
        let shifted = offset != 0 || fuzz != 0
        mismatch = mismatch || shifted
        if verbosity == Quiet || (!shifted && verbosity != Verbose) {
          continue
        }
        diagnostic.text.write("Hunk #\{number + 1} succeeded at \{position}")
        if fuzz != 0 {
          diagnostic.text.write(" with fuzz \{fuzz}")
        }
        if offset != 0 {
          diagnostic.text.write(
            " (offset \{offset} line" +
            (if offset == 1 { "" } else { "s" }) +
            ")",
          )
        }
        diagnostic.text.write(".\n")
      }
    }
  }
  (rejected, mismatch)
}

///|
async fn report_missing_target(
  diagnostic : @stdio.Output,
  preamble : Array[Bytes],
  quiet~ : Bool,
  automatic~ : Bool,
) -> Unit {
  if !quiet {
    diagnostic.text.write(
      "can't find file to patch at input line \{preamble.length() + 1}\n",
    )
    if !preamble.is_empty() {
      diagnostic.text.write(
        "The text leading up to this was:\n--------------------------\n",
      )
      for line in preamble {
        diagnostic.text.write("|")
        diagnostic.write(line)
        diagnostic.text.write("\n")
      }
      diagnostic.text.write("--------------------------\n")
    }
  }
  if automatic {
    diagnostic.text.write("No file to patch.  Skipping patch.\n")
  } else {
    diagnostic.text.write("File to patch: \nSkip this patch? [y] \n")
    if !quiet {
      diagnostic.text.write("Skipping patch.\n")
    }
  }
}
