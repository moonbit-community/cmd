///|
fn transport_for(
  options : Options,
  started : Int64,
) -> @netops.Transport raise TransferError {
  let proxy = options.proxy_url.map(url => {
    @netops.parse_absolute_url(url).for_transfer(utf8_hosts=options.utf8_hosts) catch {
      @netops.TransferError(message~, ..) =>
        raise transfer_error(
          ProxyFailure,
          message,
          context=failure_context(Connection),
        )
    }
  })
  {
    proxy,
    verify_tls: options.verify_tls,
    connect_timeout_ms: options.connect_timeout_ms,
    idle_timeout_ms: options.idle_timeout_ms,
    deadline_ms: options.max_time_ms.map(limit => started + limit.to_int64()),
  }
}

///|
async fn emit(
  observer : (async (TransferEvent) -> Unit)?,
  event : TransferEvent,
) -> Unit {
  match observer {
    Some(callback) => callback(event)
    None => ()
  }
}

///|
pub async fn transfer(
  url : String,
  output : TransferOutput,
  options : Options,
  observer? : async (TransferEvent) -> Unit,
) -> TransferResult {
  validate_options(options)
  let counter = BodySize::new(options.max_file_size)
  @netops.validate_headers(options.headers)
  let started = @async.now()
  let requested_url = url
  let included = HeaderOutput::new(output, options.show_headers)
  defer (if included is Some(headers) && headers.sink is Some(sink) {
    sink.close()
  })
  errdefer (if included is Some(headers) && headers.sink is Some(sink) {
    sink.close()
    @async.protect_from_cancel(() => sink.cleanup_after_error())
  })
  let mut parsed = @netops.parse_absolute_url(url).for_transfer(
    path_as_is=options.path_as_is,
    utf8_hosts=options.utf8_hosts,
  )
  let credential_origin = parsed.origin_key()
  let mut request_method = options.request_method
  let mut body = options.body
  let mut headers = options.headers.copy()
  let mut referer = options.referer
  let cookie_data = options.cookie_data
  let seen : Map[(String, String?, String), Bool] = Map([])
  let mut redirect_count = 0
  for ;; {
    if options.disallow_user && parsed.user_info is Some(_) {
      raise invalid_url("user information is not allowed in the URL")
    }
    let origin = parsed.origin_key()
    let key = (origin, parsed.user_info, parsed.request_target())
    if seen.contains(key) {
      raise transfer_error(
        RedirectFailure,
        "redirect loop detected at \{parsed.to_url()}",
      )
    }
    seen[key] = true
    let length = body.length()
    let per_request = request_headers(
      parsed,
      headers,
      length,
      options.resume_from,
      credentials=if origin == credential_origin {
        basic_credentials(options)
      } else {
        None
      },
      suppressed=options.suppressed_headers,
    )
    if options.range is Some(range) {
      let (name, value) = if body is EmptyBody {
        ("Range", "bytes=" + range.wire)
      } else {
        (
          "Content-Range",
          "bytes " + range.wire + "/" + length.unwrap_or(-1L).to_string(),
        )
      }
      if !@netops.has_header(per_request, name) &&
        !options.suppressed_headers.contains(name.to_lower()) {
        per_request.push(@netops.http_header(name, value))
      }
    }
    if body is BytesBody(_) &&
      !@netops.has_header(per_request, "Content-Type") &&
      !options.suppressed_headers.contains("content-type") {
      per_request.push(
        @netops.http_header("Content-Type", "application/x-www-form-urlencoded"),
      )
    }
    if referer is Some(value) &&
      !@netops.has_header(per_request, "Referer") &&
      !options.suppressed_headers.contains("referer") {
      per_request.push(@netops.http_header("Referer", value))
    }
    let stored = if options.suppressed_headers.contains("cookie") {
      None
    } else {
      match options.cookie_jar {
        Some(jar) =>
          jar.header_octets(parsed, @fsops.current_timestamp().seconds)
        None => None
      }
    }
    if @netops.has_header(per_request, "Cookie") {
      if stored is Some(value) {
        // Jar cookies precede explicit fields without merging their values.
        per_request.insert(
          0,
          @netops.http_header_bytes("Cookie", cookie_bytes(value)),
        )
      }
    } else {
      let literal = if origin == credential_origin &&
        !options.suppressed_headers.contains("cookie") {
        cookie_data.map(value => cookie_text(@utf8.encode(value)))
      } else {
        None
      }
      let value = match (stored, literal) {
        (Some(stored), Some(literal)) => Some(stored + "; " + literal)
        (Some(stored), None) => Some(stored)
        (None, Some(literal)) => Some(literal)
        (None, None) => None
      }
      if value is Some(value) {
        if value.contains("\r") || value.contains("\n") {
          // Preserve transport failure ordering for invalid literal cookie data.
          per_request.push(@netops.http_header("Cookie", value))
        } else {
          per_request.push(
            @netops.http_header_bytes("Cookie", cookie_bytes(value)),
          )
        }
      }
    }
    let transport = transport_for(options, started)
    let block : HeaderBlock = { code: 0, pending: None, length: None, }
    async fn on_line(raw : Bytes, field : HttpHeader?) -> Unit {
      emit(observer, ResponseHeader(raw, status=block.code))
      if included is Some(headers) {
        headers.line(raw, field, block.code, observer)
      }
    }
    let result = @netops.with_response(
      {
        target: match options.request_target {
          Some(path) => { ..parsed, path, query: None, }
          None => parsed
        },
        host: parsed.endpoint,
        request_method,
        headers: per_request,
        body,
        chunked: length is None && !(body is EmptyBody),
      },
      transport,
      http_version=options.http_version,
      protocol?=options.protocol,
      ca_file?=options.ca_file,
      keepalive?=options.keepalive,
      dial?=dial_target(parsed, options.destinations),
      head_response?=options.head_response,
      response_length=() => block.length,
      receive_header=event => block.receive(event, parsed, options, on_line),
      client => {
        let head = client.head()
        if !head.complete && head.code != 200 {
          raise transfer_error(
            ReceiveFailure,
            "response headers ended before completion",
            context=failure_context(ResponseHeaders),
          )
        }
        let total = client.content_length()
        emit(
          observer,
          ResponseStarted(
            url=parsed.to_url(),
            status=head.code,
            reason=head.reason,
            headers=head.fields,
            content_length=total,
          ),
        )
        if options.fail_on_http_error && head.code >= 400 {
          client.close()
          let basic_challenge = head.code == 401 &&
            head.fields.any(header => {
              header.name.to_lower() == "www-authenticate" &&
              has_basic_challenge(header.value)
            })
          raise transfer_error(
            if basic_challenge &&
              per_request.any(header => {
                header.name.to_lower() == "authorization" &&
                uses_basic_authentication(header.value)
              }) {
              AuthenticationFailure
            } else {
              HttpStatusFailure
            },
            "server returned HTTP status \{head.code} \{head.reason}",
            status=head.code,
          )
        }
        if options.max_file_size > 0L &&
          total is Some(length) &&
          length > options.max_file_size {
          raise transfer_error(
            FileSizeFailure,
            "Maximum file size exceeded",
            status=head.code,
            context=failure_context(ResponseHeaders),
          )
        }
        if is_redirect(head.code) &&
          client.header("Location") is Some(location) &&
          options.redirects is FollowRedirects(limit) {
          if redirect_count >= limit {
            client.close()
            raise transfer_error(
              RedirectFailure,
              "maximum redirects (\{limit}) exceeded",
              status=head.code,
            )
          }
          let next = @netops.resolve_location(
            parsed,
            location,
            encoded_dots=true,
          ).for_transfer(
            redirect=true,
            path_as_is=options.path_as_is &&
              (
                location.to_lower().has_prefix("http://") ||
                location.to_lower().has_prefix("https://")
              ),
            utf8_hosts=options.utf8_hosts,
          ) catch {
            @netops.TransferError(message~, ..) => {
              client.close()
              raise transfer_error(
                RedirectFailure,
                "invalid redirect target: \{message}",
                status=head.code,
              )
            }
          }
          if options.redirect_protocols is Some(allowed) &&
            !allowed.contains(next.scheme) {
            raise transfer_error(
              UnsupportedProtocol,
              "redirect protocol disabled: " + next.scheme,
            )
          }
          emit(
            observer,
            Redirected(status=head.code, from=parsed.to_url(), to=next.to_url()),
          )
          let cross_origin = parsed.origin_key() != next.origin_key()
          let (next_method, next_body, strip_entity) = rewritten_request(
            head.code,
            request_method,
            body,
            options.preserve_method_on_redirect,
            keep_post=options.keep_post.contains(head.code),
          )
          require_replayable_redirect(next_body, client.sent_bytes())
          headers = filtered_headers(
            headers,
            cross_origin,
            strip_entity,
            keep_cookie=false,
          )
          request_method = next_method
          body = next_body
          if options.auto_referer {
            referer = Some(parsed.origin() + parsed.request_target())
          }
          parsed = next
          redirect_count += 1
          client.close()
          return None
        }
        let filename = included.bind(headers => headers.suggested_name)
        let (response_offset, response_span) = client.resumed_range(
          options.resume_from,
        )
        if options.resume_from is Some(offset) &&
          offset > 0L &&
          head.code == 206 {
          match output {
            FileOutput(path~, ..) if output_path(output, filename) != Some(path) =>
              raise transfer_error(
                ProtocolFailure,
                "cannot resume into a different Content-Disposition output path",
              )
            _ => ()
          }
        }
        if options.strict_resume &&
          options.resume_from is Some(offset) &&
          offset > 0L &&
          head.code == 200 {
          if total == Some(offset) {
            client.close()
            emit(observer, Completed(received=0L, content_length=total))
            return Some({
              requested_url,
              effective_url: parsed.to_url(),
              status: head.code,
              reason: head.reason,
              headers: head.fields,
              received: 0L,
              output_path: output_path(output, filename),
              redirects: redirect_count,
            })
          }
          raise transfer_error(
            ProtocolFailure,
            "HTTP server does not seem to support byte ranges. Cannot resume.",
          )
        }
        let reader = @netops.ResponseBodyReader::new(
          if options.compressed && !options.raw {
            client.header("Content-Encoding")
          } else {
            None
          },
          rate=options.limit_rate,
          deadline?=transport.deadline_ms,
        )
        let mut wire_size = 0L
        let effective_output = match (options.resume_from, head.code, output) {
          (
            Some(offset),
            200,
            FileOutput(path~, content_disposition~, remove_on_error~, ..),
          ) if offset > 0L =>
            FileOutput(
              path~,
              mode=Truncate,
              content_disposition~,
              remove_on_error~,
            )
          _ => output
        }
        let sink = try {
          if included is Some(headers) && headers.sink is Some(opened) {
            headers.sink = None
            opened
          } else {
            TransferSink::new(effective_output, head.code, filename, observer?)
          }
        } catch {
          @netops.TransferError(..) as error =>
            raise with_failure_context(
              error,
              failure_context(ResponseBody, framing=head.framing),
            )
          error => raise error
        }
        let trailer : (async (Bytes) -> Unit)? = if options.raw {
          None
        } else if observer is Some(_) || options.show_headers {
          Some(raw => {
            emit(observer, ResponseHeader(raw, status=head.code))
            if options.show_headers && !(output is DiscardOutput) {
              sink.write_header(raw, observer)
            }
          })
        } else {
          None
        }
        let received = sink.with_scope(() => {
          try {
            if !sink.deferred_open {
              sink.start(observer, response_offset)
            }
            async fn write_body(chunk : Bytes) -> Unit {
              if counter.received == 0L && included is Some(headers) {
                headers.flush(sink, observer)
              }
              wire_size += chunk.length().to_int64()
              reader.write(chunk, bytes => {
                counter.write(bytes, sink, observer, response_offset)
                if options.unbuffered {
                  sink.flush()
                }
              })
              emit(observer, Progress(received=wire_size, content_length=total))
            }
            for ;; {
              let chunk = match
                client.read(
                  max_len=65536,
                  receive_trailer?=trailer,
                  receive_framing?=if options.raw {
                    Some(write_body)
                  } else {
                    None
                  },
                ) {
                Data(bytes) => bytes
                End => break
                Incomplete(_) => raise client.incomplete_error()
              }
              write_body(chunk)
            }
            reader.finish()
            let expected_body_length = match response_span {
              Some(_) => response_span
              None => total
            }
            if !(head.framing is Bodyless) &&
              !(options.raw && head.framing is Chunked) &&
              expected_body_length is Some(expected) &&
              wire_size != expected {
              raise transfer_error(
                PartialBodyFailure,
                "response body ended after \{wire_size} of \{expected} bytes",
              )
            }
            sink.start(observer, response_offset)
            sink.flush()
            wire_size
          } catch {
            @netops.TransferError(..) as transfer_failure => {
              sink.flush_after_failure()
              sink.close()
              sink.cleanup_after_error() catch {
                _ => ()
              }
              client.close()
              raise response_body_failure(
                transfer_failure,
                head.framing,
                received_bytes=wire_size,
                committed_bytes=sink.committed,
                write_outcome_uncertain=sink.write_uncertain,
              )
            }
            err => {
              sink.flush_after_failure()
              sink.close()
              sink.cleanup_after_error() catch {
                _ => ()
              }
              client.close()
              raise transfer_error(
                ReceiveFailure,
                "response transfer failed: \{err}",
                context=failure_context(
                  ResponseBody,
                  framing=head.framing,
                  received_bytes=wire_size,
                  committed_bytes=sink.committed,
                  write_outcome_uncertain=sink.write_uncertain,
                ),
              )
            }
          }
        })
        sink.close()
        client.close()
        emit(observer, Completed(received~, content_length=total))
        return Some({
          requested_url,
          effective_url: parsed.to_url(),
          status: head.code,
          reason: head.reason,
          headers: head.fields,
          received,
          output_path: sink.path(),
          redirects: redirect_count,
        })
      },
    )
    if result is Some(result) {
      return result
    }
  }
}
