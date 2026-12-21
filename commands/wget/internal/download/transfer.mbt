///|
fn transport_for(options : Options) -> @netops.Transport raise TransferError {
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
    deadline_ms: None,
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
  @netops.validate_headers(options.headers)
  let requested_url = url
  let mut parsed = @netops.parse_absolute_url(url).for_transfer(
    utf8_hosts=options.utf8_hosts,
    decode_iri=options.decode_iri,
  )
  let mut request_method = options.request_method
  let mut body = options.body
  let mut headers = options.headers.copy()
  let seen : Map[(String, String?, String), Bool] = Map([])
  let mut redirect_count = 0
  let mut url_challenged = false
  for ;; {
    let origin = parsed.origin_key()
    let send_basic = options.basic_preemptive ||
      url_challenged ||
      (
        parsed.user_info is None &&
        options.basic_challenged_hosts.contains(parsed.host.to_lower())
      )
    let credentials = parsed.basic_credentials(options)
    let key = (origin, parsed.user_info, parsed.request_target())
    if seen.contains(key) {
      raise transfer_error(
        RedirectFailure,
        "redirect loop detected at \{parsed.to_url()}",
      )
    }
    seen[key] = true
    let length = body.length()
    let offset = match options.resume_from {
      Some(n) => Some(n)
      None => options.start_pos
    }
    let prepared_headers = request_headers(headers, length, offset)
    let persistent = prepared_headers.persistent
    let per_request = prepared_headers.per_request
    if send_basic &&
      credentials is Some(credentials) &&
      !prepared_headers.authorization_supplied {
      per_request.insert(
        0,
        @netops.http_header(
          "Authorization",
          "Basic " + @base64.encode(@utf8.encode(credentials)),
        ),
      )
    }
    let stored = match options.cookie_jar {
      Some(jar) => jar.header_octets(parsed, @fsops.current_timestamp().seconds)
      None => None
    }
    if !@netops.has_header(per_request, "Cookie") && stored is Some(value) {
      per_request.push(@netops.http_header_bytes("Cookie", cookie_bytes(value)))
    }
    let transport = transport_for(options)
    if !@netops.has_header(persistent, "Connection") &&
      !@netops.has_header(per_request, "Connection") {
      per_request.push(
        @netops.http_header(
          "Connection",
          if options.ignore_length {
            "Close"
          } else {
            "Keep-Alive"
          },
        ),
      )
    }
    let block : HeaderBlock = {
      pending: None,
      truncated: false,
      length: Missing,
    }
    let raw = if options.save_headers { Some(Buffer()) } else { None }
    let result = @netops.with_response(
      {
        target: parsed,
        host: parsed.request_host(),
        request_method,
        headers: persistent + per_request,
        body,
        chunked: length is None && !(body is EmptyBody),
      },
      transport,
      protocol?=options.protocol,
      ca_file?=options.ca_file,
      response_length=() => block.length.value(),
      status_has_body=code => {
        code != 204 &&
        (
          code != 304 ||
          (options.content_on_error && !options.keep_output_on_not_modified)
        )
      },
      receive_header=event => {
        if options.server_response || options.save_headers {
          match event {
            Status(_, bytes) | Field(bytes) | End(bytes) => {
              if options.server_response {
                emit(observer, ResponseHeader(bytes))
              }
              if raw is Some(buffer) {
                if event is Status(_, _) {
                  buffer.reset()
                }
                buffer.write_bytesview(bytes)
              }
            }
            Eof => ()
          }
        }
        block.receive(event, options.ignore_length)
      },
      client => {
        let head = client.head()
        if !head.complete && head.code != 200 {
          raise transfer_error(
            ReceiveFailure,
            "response headers ended before completion",
            context=failure_context(ResponseHeaders),
          )
        }
        if options.cookie_jar is Some(jar) {
          let cookies = []
          for field in head.fields {
            if field.name.to_lower() == "set-cookie" &&
              parse_cookie_octets(cookie_text(field.bytes())) is Some(cookie) {
              cookies.push(cookie)
            }
          }
          jar.receive(parsed, cookies, @fsops.current_timestamp().seconds)
        }
        let total = block.length.value()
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
        let basic_challenge = head.code == 401 &&
          head.fields.any(header => {
            header.name.to_lower() == "www-authenticate" &&
            has_basic_challenge(header.value)
          })
        if basic_challenge && !send_basic && credentials is Some(_) {
          if body is StdinBody {
            client.close()
            raise transfer_error(
              InputFailure,
              "cannot replay standard input after an authentication challenge",
            )
          }
          url_challenged = true
          if parsed.user_info is None {
            options.basic_challenged_hosts[parsed.host.to_lower()] = true
          }
          seen.remove(key)
          client.close()
          return None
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
          let next = @netops.resolve_location(parsed, location).for_transfer(
            utf8_hosts=options.utf8_hosts,
            decode_iri=options.decode_iri,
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
          emit(
            observer,
            Redirected(status=head.code, from=parsed.to_url(), to=next.to_url()),
          )
          let cross_origin = parsed.origin_key() != next.origin_key()
          let (next_method, next_body, strip_entity) = rewritten_request(
            head.code,
            request_method,
            body,
          )
          headers = filtered_headers(
            headers,
            cross_origin,
            strip_entity,
            keep_cookie=true,
          )
          request_method = next_method
          body = next_body
          parsed = next
          url_challenged = false
          redirect_count += 1
          client.close()
          return None
        }
        if request_method == Head &&
          !(output is HeadersOnly) &&
          head.code == 206 &&
          !@netops.has_header(per_request, "Range") {
          raise transfer_error(
            ReceiveFailure,
            "unexpected partial response during filename discovery",
            status=head.code,
          )
        }
        let filename = if output is FileOutput(content_disposition=true, ..) {
          client
          .header("Content-Disposition")
          .bind(@netops.content_disposition_filename)
        } else {
          None
        }
        let original = output
        let output = response_output(
          output,
          parsed,
          filename,
          client.header("Content-Type"),
          options,
        )
        let rejected = (options.fail_on_http_error && head.code >= 400) ||
          options.http_error_statuses.contains(head.code)
        let skip_existing_file = output is FileOutput(path~, mode=Exclusive, ..) &&
          @fs.exists(path)
        if skip_existing_file ||
          head.code == 204 ||
          (head.code == 416 && !(output is HeadersOnly)) ||
          (output is HeadersOnly && !rejected) {
          client.close()
          emit(observer, Completed(received=0L, content_length=total))
          return Some({
            requested_url,
            effective_url: parsed.to_url(),
            status: head.code,
            reason: head.reason,
            headers: head.fields,
            received: 0L,
            output_path: if skip_existing_file {
              None
            } else {
              output_path(output)
            },
            redirects: redirect_count,
          })
        }
        let status_error = if rejected {
          Some(
            transfer_error(
              if head.code == 401 {
                AuthenticationFailure
              } else {
                HttpStatusFailure
              },
              "server returned HTTP status \{head.code} \{head.reason}",
              status=head.code,
            ),
          )
        } else {
          None
        }
        if status_error is Some(error) &&
          (
            !options.content_on_error ||
            head.code == 401 ||
            output is HeadersOnly
          ) {
          raise error
        }
        let (response_offset, response_span) = client.resumed_range(offset) catch {
          @netops.TransferError(kind~, message~, status~, context~) as error => {
            if kind == ProtocolFailure {
              raise @netops.TransferError(
                kind=ReceiveFailure,
                message~,
                status~,
                context~,
              )
            }
            raise error
          }
        }
        if options.resume_from is Some(offset) && offset > 0L {
          match output {
            FileOutput(path~, ..) if output_path(original) != Some(path) =>
              raise transfer_error(
                ProtocolFailure,
                "cannot resume into a different output path",
              )
            _ => ()
          }
        }
        let skip_existing = if (head.code == 200 || rejected) &&
          !(head.framing is Bodyless) {
          offset.unwrap_or(0L)
        } else {
          0L
        }
        if options.resume_from is Some(offset) && offset > 0L {
          match output {
            FileOutput(mode=Truncate | Unique | Exclusive | Replace(..), ..) =>
              raise transfer_error(
                ProtocolFailure,
                "retaining a resumed prefix requires append output",
              )
            _ => ()
          }
        }
        let effective_output = if options.keep_output_on_not_modified &&
          head.code == 304 {
          DiscardOutput
        } else {
          output
        }
        let reader = @netops.ResponseBodyReader::new(
          if options.compressed {
            client.header("Content-Encoding")
          } else {
            None
          },
          rate=options.limit_rate,
        )
        let sink = TransferSink::new(effective_output) catch {
          @netops.TransferError(..) as error =>
            raise with_failure_context(
              error,
              failure_context(ResponseBody, framing=head.framing),
            )
          error => raise error
        }
        let mut count = 0L
        let received = sink.with_scope(() => {
          try {
            sink.start(observer, response_offset)
            if raw is Some(buffer) && offset.unwrap_or(0L) == 0L {
              sink.write(buffer.to_bytes())
            }
            let mut skip_remaining = skip_existing
            for ;; {
              let next = client.read(max_len=65536) catch {
                @netops.TransferError(kind=ReceiveFailure | TimeoutFailure, ..) as error => {
                  if status_error is Some(_) {
                    break
                  }
                  raise error
                }
                error => raise error
              }
              let chunk = match next {
                Data(bytes) => bytes
                End => break
                Incomplete(boundary) => {
                  if status_error is Some(_) ||
                    boundary is (ChunkPayload | TrailerFields) {
                    break
                  }
                  raise client.incomplete_error()
                }
              }
              let skipped = skip_remaining
                .min(chunk.length().to_int64())
                .to_int()
              skip_remaining -= skipped.to_int64()
              count += chunk.length().to_int64()
              if skipped < chunk.length() {
                sink.start(observer, response_offset)
                reader.write(
                  if skipped == 0 {
                    chunk
                  } else {
                    chunk[skipped:].to_owned()
                  },
                  bytes => sink.write(bytes),
                )
              }
              emit(observer, Progress(received=count, content_length=total))
            }
            reader.finish()
            let expected_body_length = match response_span {
              Some(_) => response_span
              None => total
            }
            if status_error is None &&
              !(head.framing is Bodyless) &&
              expected_body_length is Some(expected) &&
              count != expected {
              raise transfer_error(
                PartialBodyFailure,
                "response body ended after \{count} of \{expected} bytes",
              )
            }
            let completed_shorter_response = head.code == 200 &&
              total == Some(count)
            if skip_remaining > 0L &&
              status_error is None &&
              !completed_shorter_response {
              raise transfer_error(
                PartialBodyFailure,
                "response ended before the already written prefix",
              )
            }
            sink.start(observer, response_offset)
            count
          } catch {
            @netops.TransferError(..) as transfer_failure => {
              sink.close()
              sink.cleanup_after_error() catch {
                _ => ()
              }
              client.close()
              raise response_body_failure(
                transfer_failure,
                head.framing,
                received_bytes=count,
                committed_bytes=sink.committed,
                write_outcome_uncertain=sink.write_uncertain,
              )
            }
            err => {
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
                  received_bytes=count,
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
        if status_error is Some(error) {
          raise error
        }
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
