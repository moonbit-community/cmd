///|
pub fn option_child_path() -> String {
  option_child_executable(@env.args()[0])
}

///|
fn option_child_executable(program : String) -> String {
  // Resolve argv[0] before changing to the fixture directory.
  let executable = @path.Path(program).resolve() catch {
    _ => abort("cannot resolve the test executable without a working directory")
  }
  executable.to_string().replace_all(old="\\", new="/")
}

///|
pub fn option_child_required(fixture : Case) -> Bool {
  fixture.id.has_prefix("tee-output-errors") ||
  fixture.args.any(arg => {
    arg.contains("${PRINTF_CHILD}") ||
    arg.contains("${STDIN_CHILD}") ||
    arg.contains("${PRINTENV_CHILD}") ||
    arg.contains("${FALSE_CHILD}") ||
    arg.contains("${PWD_CHILD}") ||
    arg.contains("${RG_PREPROCESSOR}")
  })
}

///|
fn option_child_words(kind : String) -> Array[String] {
  [option_child_path(), "--option-test-helper", kind]
}

///|
fn option_child_source(kind : String) -> String {
  "'" +
  option_child_path().replace_all(old="'", new="'\\''") +
  "' --option-test-helper " +
  kind
}

///|
pub async fn run_option_child(args : ArrayView[String]) -> Int32 {
  match args {
    ["false", "--emit", marker] => {
      @stdio.stdout.text.write(marker)
      1
    }
    ["false", ..] => 1
    ["stdin", ..] => {
      @stdio.stdout.write_reader(@stdio.stdin)
      0
    }
    ["pwd", ..] => {
      @stdio.stdout.text.write(@fs.realpath(".") + "\n")
      0
    }
    ["printenv", .. names] => {
      let mut status = 0
      for name in names {
        match @env.get_env_var(name) {
          Some(value) => @stdio.stdout.text.write(value + "\n")
          None => status = 1
        }
      }
      status
    }
    ["printf", format, .. values] => {
      let chars = format.iter().collect()
      let mut argument = 0
      let mut first = true
      while first || argument < values.length() {
        first = false
        let before = argument
        let output = StringBuilder()
        for index = 0; index < chars.length(); {
          if chars[index] == '%' && index + 1 < chars.length() {
            guard chars[index + 1] is ('s' | '%') else {
              fail("fixture supports only %s and %%")
            }
            if chars[index + 1] == '%' {
              output.write_char('%')
            } else {
              output.write_string(values.get(argument).unwrap_or(""))
              argument += 1
            }
            continue index + 2
          }
          if chars[index] == '\\' &&
            index + 1 < chars.length() &&
            chars[index + 1] == 'n' {
            output.write_char('\n')
            continue index + 2
          }
          output.write_char(chars[index])
          continue index + 1
        }
        @stdio.stdout.text.write(output.to_string())
        if argument == before {
          break
        }
      }
      0
    }
    _ => fail("unknown controlled option child")
  }
}
