///|
pub(all) suberror ShellError {
  ShellError(String)
}

///|
#derive(Eq)
priv enum WordPart {
  Text(String)
  QuotedText(String)
  Variable(String, Bool)
  CommandSubstitution(String, Bool)
  LengthVariable(String, Bool)
  Positional(Int32, Bool)
  LastStatus(Bool)
  ArgCount(Bool)
  AllArgs(Bool, Bool)
  Arithmetic(String, Bool)
  DefaultVariable(String, String, String, Bool)
}

///|
#derive(Eq)
priv struct Word {
  parts : Array[WordPart]
  preserve_empty : Bool
}

///|
#derive(Eq)
priv enum Token {
  WordToken(Word)
  Sequence
  AndIf
  OrIf
  Pipe
  RedirectIn
  RedirectOut
  RedirectAppend
  RedirectError
  RedirectErrorAppend
  RedirectHereDoc(String, Bool)
  RedirectCopy(Int32)
  LParen
  RParen
  LBrace
  RBrace
  CaseEnd
}

///|
priv enum Redirect {
  InputFile(Word)
  OutputFile(Word, Bool, Bool)
  HereDocument(String, Bool)
  CopyDescriptor(Int32, Word)
}

///|
priv enum ExpandedRedirect {
  ReadPath(String)
  WritePath(String, Bool, Bool)
  HereBody(String, Bool)
  CopyTarget(Int32, String)
}

///|
priv struct Command {
  words : Array[Word]
  redirects : Array[Redirect]
}

///|
priv struct Pipeline {
  commands : Array[Command]
}

///|
priv enum Connector {
  Always
  OnSuccess
  OnFailure
}

///|
priv struct Job {
  connector : Connector
  statement : Statement
}

///|
priv struct CaseArm {
  patterns : Array[Word]
  body : Array[Job]
}

///|
priv enum Statement {
  Pipeline(Pipeline)
  IfStatement(Array[Job], Array[Job], Array[Job])
  CaseStatement(Word, Array[CaseArm])
  ForStatement(String, Array[Word], Array[Job])
  LoopStatement(Array[Job], Array[Job], Bool)
  FunctionStatement(String, Array[Job])
  GroupStatement(Array[Job], Bool)
}

///|
priv struct Context {
  env : Map[String, String]
  exported : Set[String]
  mut positional : Array[String]
  name : String
  mut cwd : String
  mut last_status : Int32
  mut last_signal : Int32?
  mut flow : Flow
  mut tested : Bool
  mut input : &@io.BinaryReader?
  mut outputs : Outputs
  mut output_buffer_allocated : Bool
  functions : Map[String, Array[Job]]
  options : Set[OptionFlag]
  mut loop_depth : Int32
  mut call_depth : Int32
  mut substitution_status : Int32?
}

///|
priv enum Flow {
  Running
  ExitShell
  ExpansionFailure
  ReturnFromCall
  BreakLoop(Int32)
  ContinueLoop(Int32)
}

///|
/// Consume one loop level. A local continue advances this loop, while
/// any remaining transfer must propagate to the enclosing scope.
fn Context::leave_loop(self : Context) -> Bool {
  match self.flow {
    Running => false
    BreakLoop(n) => {
      self.flow = if n > 1 { BreakLoop(n - 1) } else { Running }
      true
    }
    ContinueLoop(n) => {
      self.flow = if n > 1 { ContinueLoop(n - 1) } else { Running }
      n > 1
    }
    ExitShell | ExpansionFailure | ReturnFromCall => true
  }
}

///|
priv suberror ParseIssue {
  IncompleteSyntax(String)
  InvalidSyntax(String)
}

///|
fn ParseIssue::shell_error(self : ParseIssue) -> ShellError {
  match self {
    IncompleteSyntax(message) | InvalidSyntax(message) => ShellError(message)
  }
}
