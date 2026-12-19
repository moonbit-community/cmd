# Network transport

Perform one scoped HTTP exchange using public MoonBit TCP/TLS APIs.

## Usage

Build a `Request` with its target, method, headers and body, then call
`with_response(request, transport, callback)`. Read the response inside the
callback with `ResponseScope::read`; the connection closes on return, error
or cancellation. The optional `http_version` argument selects HTTP/1.0 or HTTP/1.1. HTTP/1.1 is the default. An HTTP/1.0 upload needs a known body length.

| API | Purpose |
| --- | --- |
| parse_absolute_url, resolve_location, remote_name, matches_no_proxy | Parse targets, resolve redirects, derive filenames and match proxy exclusions. |
| Request, Transport | Supply final request fields, body framing, proxy/TLS settings and deadlines. |
| with_response | Open one exchange and run a callback with its response scope. |
| ResponseScope::head, header, content_length, resumed_range | Inspect ordered fields and framing, read combined field values, and validate a resumed byte range. |
| ResponseScope::read, incomplete_error, sent_bytes | Read bounded chunks, describe premature EOF and observe upload progress. |
| ResponseBodyReader::new, write, finish | Feed body chunks to an output callback, limit the encoded byte rate and validate the end of a gzip or zlib stream. |
| ResponseLine, BodyRead | Preserve raw header/EOF events and exact body-completion boundaries. |
| idna_host, cookie_public_suffix | Normalize hostnames and query the pinned public-suffix data. |

See [the generated interface](pkg.generated.mbti) for signatures and
[exchange tests](exchange_wbtest.mbt) for executable usage.

## Notes

- TCP, TLS and upload streams use `moonbitlang/core/async`. HTTPS accepts
  peer closure for close-delimited responses. Fixed lengths and chunk framing
  are still checked by the HTTP reader.
- HTTP/1.0 and HTTP/1.1 support fixed-length, chunked, close-delimited and
  bodyless responses. The scope returns encoded bytes. The optional `receive_framing` callback receives validated chunk size lines, separators and trailer lines in wire order. Pass a content coding
  to `ResponseBodyReader` for optional streaming decoding. Earlier body bytes can
  be delivered before a later framing failure. A framing callback error propagates
  as a failure. Only a premature end of the input yields `Incomplete`.
- Empty chunks leave the decoder unchanged, including after a complete gzip member.
  A rate-limited reader checks its deadline before delivering each input block,
  even if that block requires no delay.
- Before appending a resumed 206 response, call `resumed_range` with the existing
  byte count. It accepts the `bytes` unit in any letter case, checks decimal
  positions and compares the span with the admitted length when available.
- The exchange can select an IP family, a direct TCP endpoint, keepalive
  settings and a PEM trust file. The URL still supplies the TLS server name.
- A header reader can supply its admitted body length through `response_length`.
  Returning `None` permits reading until close. Chunked and bodyless framing
  keep their HTTP precedence. The original fields remain available in the scope.
- A command can select which final status codes have a body through `status_has_body`.
  HEAD, interim responses and successful CONNECT exchanges always finish at the headers.
- Upload chunk sizes use lowercase hexadecimal byte counts. Public-suffix
  lookup follows the generated table's lexical order. IDNA lookup includes
  both endpoints of each Unicode range.
- Callers supply the complete request header list, including User-Agent.
  Raw response bytes remain available alongside readable header values.
  Response lines, cumulative headers, field counts and interim responses have
  explicit size/count limits. A response reader can observe each validated chunked trailer, including its CRLF. The `head_response` option controls HEAD framing independently of the method token.
- Redirects, retries, credential and cookie policies, resume decisions and output commitment
  belong to the curl/wget download packages. This API performs one request.
- A response scope must not escape its callback for later reads.
  Transfer errors retain phase, framing and byte progress; a failed output
  write can have effects that the public writer API cannot count exactly.

URL adapters can remove RFC 3986 dot segments while preserving repeated slashes. The `encoded_dots` option also recognizes `%2e` and `%2E` in complete dot segments. Other escapes stay intact.

See the [compatibility guide](../../docs/compatibility.md) and
[HTTP decisions](../../docs/adr/0005-transfer.md) for the supported profile.
