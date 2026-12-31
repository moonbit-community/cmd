///|
pub async fn run_main(args : ArrayView[String]) -> Int32 {
  match args {
    [] | ["--help" | "-h" | "help"] => @stdio.stdout.text.write(metadata_help())
    ["--version" | "-V"] => @stdio.stdout.text.write("hub \{MODULE_VERSION}\n")
    _ => return @cli.execute(args)
  }
  0
}
