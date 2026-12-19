///|
/// Each input byte maps to one output byte or is deleted. Compaction can
/// never overtake the read position, so one buffer serves both directions.
async fn transform_stream(
  mapping : FixedArray[Byte?],
  squeeze : FixedArray[Bool],
) -> Unit {
  let mut previous : Byte? = None
  let buffer = FixedArray::make(@stream.chunk_size, b'\x00')
  let bytes = buffer.unsafe_reinterpret_as_bytes()
  while @stdio.stdin.read_into(buffer.mut_view()) is n && n > 0 {
    let mut written = 0
    for i in 0..<n {
      guard mapping[buffer[i].to_int()] is Some(byte) else { continue }
      if previous == Some(byte) && squeeze[byte.to_int()] {
        continue
      }
      buffer[written] = byte
      written += 1
      previous = Some(byte)
    }
    if written > 0 {
      @stdio.stdout.write(bytes[:written])
    }
  }
}

///|
pub async fn run_main() -> Unit {
  let args = @env.args()[1:]
  if args is ["--version"] {
    @stdio.stdout.text.write("tr \{MODULE_VERSION}\n")
    return
  }
  let parsed = @args.parse(args, option_specs()) catch {
    CliError(option~, message~, ..) => {
      @stdio.stderr.text.write("tr: \{message}: '\{option}'\n")
      @env.exit(1)
      return
    }
  }
  if parsed.contains("help") {
    @stdio.stdout.text.write(metadata_help())
    return
  }
  let delete = parsed.contains("delete")
  let squeeze_repeats = parsed.contains("squeeze-repeats")
  let complement = parsed.contains("complement") ||
    parsed.contains("complement-short")
  let truncate_set1 = parsed.contains("truncate-set1")
  let sets = parsed.operands
  if sets.is_empty() {
    @stdio.stderr.text.write("tr: missing operand\n")
    @env.exit(1)
    return
  }
  if sets.length() > 2 {
    @stdio.stderr.text.write("tr: extra operand '\{sets[2]}'\n")
    @env.exit(1)
    return
  }
  try {
    let set1_details = @sets.expand_set_details(sets[0], None)
    let set1_bytes = if complement {
      @sets.complement_set(set1_details.bytes)
    } else {
      set1_details.bytes
    }
    let set2_details = if sets.length() > 1 {
      Some(@sets.expand_set_details(sets[1], Some(set1_bytes.length())))
    } else {
      None
    }
    if @env.get_env_var("POSIXLY_CORRECT") is None {
      for warning in set1_details.warnings {
        @stdio.stderr.text.write(warning)
      }
      for details in set2_details {
        for warning in details.warnings {
          @stdio.stderr.text.write(warning)
        }
      }
    }
    let mapping : FixedArray[Byte?] = FixedArray::makei(256, i => {
      Some(i.to_byte())
    })
    if delete {
      for byte in set1_bytes {
        mapping[byte.to_int()] = None
      }
    }
    let squeeze = match (delete, set2_details) {
      (true, None) if squeeze_repeats =>
        raise @sets.CliError(
          "tr: two sets must be given when both deleting and squeezing repeats",
        )
      (false, None) if !squeeze_repeats =>
        raise @sets.CliError("tr: two sets must be given when translating")
      (_, None) => set1_bytes
      (true, Some(details)) => {
        if !squeeze_repeats {
          raise @sets.CliError(
            "tr: extra operand '\{sets[1]}' (a second set is only used with -s)",
          )
        }
        if details.indefinite_repeats > 0 {
          raise @sets.CliError(
            "tr: [c*] repetition in SET2 is valid only when translating",
          )
        }
        details.bytes
      }
      (false, Some(details)) => {
        @sets.validate_translation_sets(set1_details, details, complement)
        let target = details.bytes
        if target.is_empty() && !truncate_set1 && !set1_bytes.is_empty() {
          raise @sets.CliError("tr: SET2 must be non-empty when translating")
        }
        for i, byte in set1_bytes {
          if truncate_set1 && i >= target.length() {
            break
          }
          mapping[byte.to_int()] = Some(target[i.min(target.length() - 1)])
        }
        target
      }
    }
    transform_stream(
      mapping,
      if squeeze_repeats {
        @sets.membership(squeeze)
      } else {
        FixedArray::make(256, false)
      },
    )
  } catch {
    @sets.CliError(msg) => {
      @stdio.stderr.text.write("\{msg}\n")
      @env.exit(1)
      return
    }
    err => {
      @stdio.stderr.text.write("tr: \{@stream.transport_cause(err)}\n")
      @env.exit(1)
      return
    }
  }
}
