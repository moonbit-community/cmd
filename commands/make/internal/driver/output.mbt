///|
// GNU opens the directory message pair on first output. In particular a
// question-only invocation can finish without printing either line.
priv struct MakeOutput {
  mut cwd : String
  program : String
  mut enabled : Bool
  mut entered : Bool
}

///|
fn MakeOutput::new(cwd : String, level : Int32, enabled : Bool) -> MakeOutput {
  {
    cwd,
    program: if level == 0 {
      "make"
    } else {
      "make[\{level}]"
    },
    enabled,
    entered: false,
  }
}

///|
async fn MakeOutput::enter(self : MakeOutput) -> Unit {
  if self.enabled && !self.entered {
    self.entered = true
    @stdio.stdout.text.write(
      "\{self.program}: Entering directory '\{self.cwd}'\n",
    )
  }
}

///|
async fn MakeOutput::leave(self : MakeOutput) -> Unit {
  if self.entered {
    @stdio.stdout.text.write(
      "\{self.program}: Leaving directory '\{self.cwd}'\n",
    )
  }
}

///|
fn Recipe::failure(self : Recipe, target : String, status : Int32) -> String {
  let location = if self.source == "<builtin>" {
    self.source
  } else {
    "\{self.source}:\{self.line_number}"
  }
  "[\{location}: \{target}] Error \{status}"
}
