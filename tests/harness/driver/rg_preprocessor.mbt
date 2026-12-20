///|
// Portable observation fixture, invoked only through an explicitly selected --pre.
async fn run_rg_preprocessor(mode : String, args : ArrayView[String]) -> Unit {
  guard args is [path] && @fs.exists(path) else {
    fail("preprocessor argv/cwd was not preserved")
  }
  match mode {
    "marker" => @stdio.stdout.write(b"transformed\n")
    "copy" => {
      let chunk = FixedArray::make(7, b'\x00')
      for ;; {
        let count = @stdio.stdin.read_into(chunk.mut_view())
        if count == 0 {
          return
        }
        @stdio.stdout.write(Bytes::from_array(chunk[:count]))
      }
    }
    "partial-failure" => {
      @stdio.stdout.write(b"alpha\n")
      @stdio.stderr.write(b"preprocessor failed\n")
      @env.exit(3)
    }
    "stream" => {
      let chunk = Bytes::makei(8192, i => b"alpha\n"[i % 6])
      for ;; {
        // This fixture's consumer deliberately closes stdout after matching.
        // A closed pipe ends the producer without adding a child diagnostic.
        @stdio.stdout.write(chunk) catch {
          _ => return
        }
      }
    }
    _ => fail("unknown rg preprocessor fixture")
  }
}
