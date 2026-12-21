///|
priv enum Action {
  Compress
  Decompress
  Test
  List
  Help
  Version
  License
  InvalidSuffix
}

///|
fn Action::test_only(self : Action) -> Bool {
  self is (Test | List)
}

///|
priv enum Metadata {
  Default
  Omit
  Preserve
}

///|
priv struct Options {
  action : Action
  operands : Array[String]
  verbosity : Verbosity
  metadata : Metadata
  suffix : String
  level : Int32
  force : Int32
  kept : Bool
  stdout : Bool
  recursive : Bool
  ascii : Bool
  synchronous : Bool
  rsyncable : Bool
}

///|
let gzip_levels : Array[String] = [
  "fast", "2", "3", "4", "5", "6", "7", "8", "best",
]

///|
fn parse_options(
  command : String,
  args : ArrayView[String],
  defaults : String?,
  posix~ : Bool,
) -> Options raise @args.CliError {
  let mut action : Action = if command == "gzip" {
    Compress
  } else {
    Decompress
  }
  let mut verbosity : Verbosity = Normal
  let mut metadata : Metadata = Default
  let mut suffix = ".gz"
  let mut level = 6
  let mut force = 0
  let mut kept = false
  let mut stdout = command == "zcat"
  let mut recursive = false
  let mut ascii = false
  let mut synchronous = false
  let mut rsyncable = false
  let specs = compression_options()
  // The pinned build recognizes -Z even though it cannot create LZW data.
  specs.push(@args.flag("lzw", short='Z'))
  fn apply_encoding_option(option : String) {
    match option {
      "synchronous" => synchronous = true
      "rsyncable" => rsyncable = true
      _ => if gzip_levels.search(option) is Some(index) { level = index + 1 }
    }
  }
  if defaults is Some(value) && !value.is_empty() {
    let words = value
      .replace_all(old="\t", new=" ")
      .split(" ")
      .filter(word => !word.is_empty())
      .map(word => word.to_owned())
      .collect()
    ignore(
      @args.scan_gnu_options(words[:], specs, posix~, ignore_invalid=true, (
        option,
        _,
      ) => {
        apply_encoding_option(option)
        false
      }),
    )
  }
  let operands = @args.scan_gnu_options(args, specs, posix~, (option, value) => {
    match option {
      "help" => action = Help
      "version" => action = Version
      "license" => action = License
      "lzw" =>
        raise CliError(
          kind=InvalidValue,
          option~,
          message="-Z not supported in this version",
        )
      "bits" =>
        if value is Some(bits) && bits.iter().any(c => c < '0' || c > '9') {
          raise CliError(
            kind=InvalidValue,
            option~,
            message="-b operand is not an integer",
          )
        }
      "suffix" => {
        suffix = value.unwrap()
        if suffix.contains("/") {
          action = InvalidSuffix
        }
      }
      "verbose" => verbosity = Verbose
      "quiet" => verbosity = Quiet
      "name" => metadata = Preserve
      "no-name" => metadata = Omit
      "list" => action = List
      "test" => if !(action is List) { action = Test }
      "decompress" => if action is Compress { action = Decompress }
      "ascii" => ascii = true
      "keep" => kept = true
      "force" => force += 1
      "recursive" => recursive = true
      "stdout" => stdout = true
      _ => apply_encoding_option(option)
    }
    action is (Help | Version | License | InvalidSuffix)
  })
  {
    action,
    operands,
    verbosity,
    metadata,
    suffix,
    level,
    force,
    kept,
    stdout,
    recursive,
    ascii,
    synchronous,
    rsyncable,
  }
}
