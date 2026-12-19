///|
pub async fn run_main() -> Unit {
  match @env.args()[1:] {
    ["--help"] => @stdio.stdout.text.write(metadata_help())
    ["--version"] => @stdio.stdout.text.write("false \{MODULE_VERSION}\n")
    _ => @env.exit(1)
  }
}
