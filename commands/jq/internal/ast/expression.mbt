///|
// Adapted from MoonJQ 0.2.0 for local ownership and current syntax.
// See ../../THIRD_PARTY_NOTICES.md for source and license information.

///|
/// jq expression AST
#derive(Eq, ToJson, Debug)
pub(all) enum Expr {
  // Core
  Identity // .
  Literal(Literal) // null, true, 123, "str"
  Constant(Json) // linked data and already evaluated values
  At(Expr, Int32) // source position for linked-program diagnostics
  BuiltinCall(String, Array[Expr], Expr) // a lexical override or its builtin body
  Pipe(Expr, Expr) // expr | expr
  Comma(Expr, Expr) // expr, expr
  // Access
  Key(String) // .foo
  Index(Array[Int32]) // .[0], .[1,2,3], .[] (empty = iterator)
  Slice(Int32?, Int32?) // .[2:4], .[2:], .[:4]
  Optional(Expr) // expr?
  // Constructors
  ArrayConstruct(Expr?) // [expr] or []
  ObjectConstruct(Array[(Expr, Expr?)]) // {key: value, ...}
  // Operations
  Operation(Expr, BinaryOp, Expr) // expr op expr
  // Built-ins (Phase 2b)
  Length // length
  Keys // keys
  UnsortedKeys
  SelectInput(InputKind)
  Convert(Conversion)
  SearchSorted(Expr)
  Values // values
  Type // type
  Empty // empty
  Not // not
  // Array/Object functions
  Map(Expr) // map(expr)
  Select(Expr) // select(expr)
  Sort // sort
  SortBy(Expr) // sort_by(expr)
  Reverse // reverse
  Flatten(Int32?) // flatten, flatten(n)
  Unique // unique
  UniqueBy(Expr) // unique_by(expr)
  GroupBy(Expr) // group_by(expr)
  Combinations // combinations - cartesian product
  Transpose // transpose - matrix transpose
  // Numeric
  Negate(Expr)
  UnaryMath(UnaryMath)
  BinaryMath(BinaryMath, Expr, Expr)
  Add // add (sum array)
  Floor // floor
  Sqrt // sqrt
  Min // min
  MinBy(Expr) // min_by(expr)
  Max // max
  MaxBy(Expr) // max_by(expr)
  Round // round
  Ceil // ceil
  Abs // abs
  // String operations
  Split(String) // split(sep)
  Join(String) // join(sep)
  StartsWith(String) // startswith(str)
  EndsWith(String) // endswith(str)
  Contains(Expr) // contains(value)
  Inside(Expr) // inside(value)
  // Object/Array operations
  Has(Expr) // has(key)
  In(Expr) // in(object)
  ToEntries // to_entries
  FromEntries // from_entries
  WithEntries(Expr) // with_entries(expr)
  MapValues(Expr) // map_values(expr)
  // Iteration helpers
  Range(Int32) // range(n)
  RangeFromTo(Expr, Expr) // range(from;to)
  RangeWithStep(Expr, Expr, Expr) // range(from;to;step)
  First // first
  FirstGen(Expr) // first(generator)
  Last // last
  LastGen(Expr) // last(generator)
  Repeat(Expr) // repeat(expr)
  IndicesOf(Expr) // indices(value) - find all indices
  IndexOf(Expr) // index(value) - find first index
  // Predicates
  Any // any
  AnyGen(Expr, Expr) // any(generator; condition)
  All // all
  AllGen(Expr, Expr) // all(generator; condition)
  // Control flow (Phase 2c)
  IfThenElse(Expr, Expr, Expr) // if cond then a else b end
  TryCatch(Expr, Expr?) // try expr catch handler
  // Variables and Reduce
  Variable(String) // $var
  As(Expr, String, Expr) // expr as $var | expr
  Reduce(Expr, String, Expr, Expr) // reduce expr as $var (init; update)
  Foreach(Expr, String, Expr, Expr, Expr?) // foreach expr as $var (init; update; extract?)
  // Advanced
  Recurse // recurse, ..
  RecurseWith(Expr, Expr) // recurse(f; cond)
  Walk(Expr) // walk(expr)
  Path(Expr) // path(expr)
  // Assignment
  Update(Expr, Expr) // |=
  Assign(Expr, Expr) // =
  Alternative(Expr, Expr) // //
  AddAssign(Expr, Expr) // +=
  SubAssign(Expr, Expr) // -=
  MulAssign(Expr, Expr) // *=
  DivAssign(Expr, Expr) // /=
  ModAssign(Expr, Expr) // %=
  AltAssign(Expr, Expr) // //=
  Format(String) // @base64, @uri, @csv, @json, @html, @text
  StringInterpolation(Array[(String, Expr?)]) // "text \(expr) more"
  // User-defined functions
  FunctionDef(String, Array[String], Expr) // def name(params): body
  FunctionCall(String, Array[Expr]) // name(args)
  // Additional string functions
  LTrimStr(String) // ltrimstr(str)
  RTrimStr(String) // rtrimstr(str)
  AsciiUpcase // ascii_upcase
  AsciiDowncase // ascii_downcase
  Explode // explode - string to array of code points
  Implode // implode - array of code points to string
  ToJsonString // tojson - convert to JSON string
  FromJsonString // fromjson - parse JSON string
  // Additional array functions
  Nth(Int32) // nth(n)
  RIndex(Expr) // rindex(value)
  // Path functions
  Paths // paths
  PathsWithFilter(Expr) // paths(filter)
  LeafPaths // leaf_paths
  GetPath(Expr) // getpath(path)
  SetPath(Expr, Expr) // setpath(path; value)
  DelPaths(Expr) // delpaths(paths)
  // Control flow
  Limit(Int32, Expr) // limit(n; expr)
  Until(Expr, Expr) // until(cond; update)
  While(Expr, Expr) // while(cond; update)
  // Math functions
  Pow(Expr) // pow(base; exp)
  Log // log (natural log)
  Exp // exp (e^x)
  Sin // sin
  Cos // cos
  Tan // tan
  Asin // asin
  Acos // acos
  Atan // atan
  // Regex functions (stubs for now)
  Test(String) // test(regex)
  Match(String) // match(regex)
  Capture(String) // capture(regex)
  Scan(String) // scan(regex) - extract all matches
  Splits(String) // splits(regex)
  Sub(String, String) // sub(regex; replacement)
  GSub(String, String) // gsub(regex; replacement)
}

///|
/// Preserve method-style access to derived equality operations.
pub extend Expr with Eq::{not_equal, equal}

///|
/// Preserve method-style access to derived JSON conversion.
pub extend Expr with ToJson::{to_json}

///|
/// Preserve method-style access to derived debug representation.
pub extend Expr with @debug.Debug::{to_repr}

///|
pub impl Show for Expr with fn output(self, logger) {
  logger.write_string(@debug.render(self.to_repr(), max_depth=2147483647))
}

///|
/// Preserve method-style access to display operations.
pub extend Expr with Show::{to_string, output}
