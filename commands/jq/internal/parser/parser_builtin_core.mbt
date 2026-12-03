///|
// Adapted from MoonJQ 0.2.0 for local ownership and current syntax.
// See ../../THIRD_PARTY_NOTICES.md for source and license information.

///|
/// Parse core built-ins
fn Parser::parse_builtin_core(_self : Parser, name : String) -> @ast.Expr? {
  match name {
    "length" => Some(Length)
    "keys" => Some(Keys)
    "keys_unsorted" => Some(UnsortedKeys)
    "arrays" => Some(SelectInput(Arrays))
    "objects" => Some(SelectInput(Objects))
    "iterables" => Some(SelectInput(Iterables))
    "booleans" => Some(SelectInput(Booleans))
    "numbers" => Some(SelectInput(Numbers))
    "normals" => Some(SelectInput(Normals))
    "finites" => Some(SelectInput(Finites))
    "strings" => Some(SelectInput(Strings))
    "nulls" => Some(SelectInput(Nulls))
    "scalars" => Some(SelectInput(Scalars))
    "isfinite" => Some(Convert(IsFinite))
    "isinfinite" => Some(Convert(IsInfinite))
    "isnormal" => Some(Convert(IsNormal))
    "isnan" => Some(Convert(IsNan))
    "tonumber" => Some(Convert(ToNumber))
    "toboolean" => Some(Convert(ToBoolean))
    "utf8bytelength" => Some(Convert(Utf8Length))
    "ltrim" => Some(Convert(TrimLeft))
    "rtrim" => Some(Convert(TrimRight))
    "trim" => Some(Convert(Trim))
    "values" => Some(Values)
    "type" => Some(Type)
    "empty" => Some(Empty)
    "not" => Some(Not)
    _ => None
  }
}
