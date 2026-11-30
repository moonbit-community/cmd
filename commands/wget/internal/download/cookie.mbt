///|
priv enum WgetCookieExpiry {
  Age(Double)
  Date(Int64)
}

///|
priv struct Cookie {
  name : String
  value : String
  path : String?
  domain : String?
  secure : Bool
  wget_expiry : Array[WgetCookieExpiry]
}
