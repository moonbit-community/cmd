///|
test "outgoing headers validate serialized bytes and their readable projection" {
  for
    header in [
      http_header_bytes("Cookie", b"sid=one\nInjected: yes"),
      HttpHeader::{
        name: "Cookie",
        value: "safe",
        octets: Some(b"safe\r\nInjected: yes"),
      },
      HttpHeader::{ name: "Content-Length", value: "1", octets: Some(b"2"), },
    ] {
    try validate_headers([header]) catch {
      TransferError(kind~, ..) => assert_eq(kind, ProtocolFailure)
    } noraise {
      _ => fail("inconsistent or line-injected header accepted")
    }
  }
  validate_headers([
    http_header_bytes("Cookie", b"sid=\xff"),
    http_header_bytes("Cookie", b"sid=one\rtwo"),
  ])
}

///|
async test "response header limit counts fields rather than the terminating blank line" {
  @async.with_timeout(10000, () => {
    @async.with_task_group(group => {
      for count in [1024, 1025] {
        let response = "HTTP/1.1 204 No Content\r\n" +
          Array::make(count, "X-Field: value\r\n").join("") +
          "\r\n"
        let server = serve_raw_response(group, response)
        try
          with_response(
            exchange_test_request(server.local_addr().port.to_int()),
            exchange_test_transport(),
            scope => assert_eq(scope.head().fields.length(), 1024),
          )
        catch {
          TransferError(kind~, ..) => {
            assert_eq(count, 1025)
            assert_eq(kind, ReceiveFailure)
          }
          error => raise error
        } noraise {
          _ => assert_eq(count, 1024)
        }
      }
    })
  })
}

///|
async fn complete_body(scope : ResponseScope) -> Bytes {
  let body = Buffer()
  for ;; {
    match scope.read() {
      Data(bytes) => body.write_bytesview(bytes)
      End => return body.to_bytes()
      Incomplete(_) => fail("expected a complete response")
    }
  }
}

///|
async test "wire chunked framing overrides Content-Length and accepts extensions and trailers" {
  @async.with_timeout(10000, () => {
    @async.with_task_group(group => {
      let server = serve_raw_response(
        group, "HTTP/1.1 200 OK\r\nTransfer-Encoding: Chunked\r\nContent-Length: 999\r\n\r\n5;name=value\r\nhello\r\n0\r\nX-Trailer: yes\r\n\r\n",
      )
      with_response(
        exchange_test_request(server.local_addr().port.to_int()),
        exchange_test_transport(),
        scope => {
          assert_eq(scope.head().framing, Chunked)
          assert_true(
            scope.head().fields.contains(http_header("Content-Length", "999")),
          )
          assert_eq(complete_body(scope), b"hello")
        },
      )
    })
  })
}

///|
async test "wire unknown length uploads stream independent chunks and a final terminator" {
  @async.with_timeout(10000, () => {
    @async.with_task_group(group => {
      let frames : Array[Bytes] = []
      let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
      group.add_defer(() => server.close())
      let expected = b"f\r\n0123456789abcde\r\n10\r\n0123456789abcdef\r\n0\r\n\r\n"
      group.spawn_bg(no_wait=true, () => {
        server.run_forever(connection => {
          let headers = StringBuilder()
          let text = @io.Utf8Reader(connection)
          while text.read_until("\r\n") is Some(line) && line != "" {
            headers.write_string(line + "\r\n")
          }
          assert_true(
            headers.to_string().contains("Transfer-Encoding: chunked\r\n"),
          )
          assert_false(headers.to_string().contains("Content-Length:"))
          frames.push(connection.read_exactly(expected.length()))
          connection.write(b"HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n")
        })
      })
      let parsed = parse_absolute_url(
        "http://127.0.0.1:\{server.local_addr().port.to_int()}/upload",
      )
      let transport = exchange_test_transport()
      let wire = open_transport(parsed, transport)
      defer wire.close()
      let request : Request = {
        target: parsed,
        host: parsed.endpoint,
        request_method: Post,
        headers: [],
        body: StdinBody,
        chunked: true,
      }
      // A rejected request must leave the connection untouched.
      try
        wire.start_exchange(
          { ..request, headers: [http_header("Content-Length", "31")], },
          transport,
          Http10,
        )
      catch {
        TransferError(kind~, ..) => assert_eq(kind, UploadFailure)
        error => raise error
      } noraise {
        _ => fail("HTTP/1.0 accepted a chunked upload")
      }
      let upload = wire.start_exchange(request, transport, Http11)
      upload.write(b"0123456789abcde")
      upload.write(b"")
      upload.write(b"0123456789abcdef")
      upload.send(EmptyBody)
      assert_eq(wire.request_payload_bytes, 31L)
      let (response, _) = wire.response(Post)
      assert_eq(response.code, 200)
      assert_eq(frames, [expected])
    })
  })
}

///|
async test "an ignored length preserves the original response fields and reads until close" {
  @async.with_timeout(10000, () => {
    @async.with_task_group(group => {
      let server = serve_raw_response(
        group, "HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nhello",
      )
      with_response(
        exchange_test_request(server.local_addr().port.to_int()),
        exchange_test_transport(),
        response_length=() => None,
        scope => {
          assert_eq(scope.head().framing, CloseDelimited)
          assert_eq(scope.content_length(), None)
          assert_eq(scope.header("content-length"), Some("2"))
          assert_eq(complete_body(scope), b"hello")
        },
      )
    })
  })
}

///|
test "status-specific body handling preserves HEAD and successful CONNECT framing" {
  assert_false(response_has_body(304, Get))
  assert_true(response_has_body(304, Get, status_has_body=code => code == 304))
  for (request_method, code) in [(Head, 304), (Get, 103), (Connect, 200)] {
    assert_false(
      response_has_body(code, request_method, status_has_body=_ => true),
    )
  }
}

///|
async test "a framing callback failure cannot turn into a peer EOF" {
  @async.with_timeout(5000, () => {
    @async.with_task_group(group => {
      let server = serve_raw_response(
        group, "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n1\r\nx\r\n0\r\n\r\n",
      )
      with_response(
        exchange_test_request(server.local_addr().port.to_int()),
        exchange_test_transport(),
        scope => {
          try
            scope.read(receive_framing=_ => raise @io.ReaderError::UnexpectedEof)
          catch {
            TransferError(kind~, context~, ..) => {
              assert_eq(kind, ReceiveFailure)
              assert_eq(
                context,
                Some(failure_context(ResponseBody, framing=Chunked)),
              )
            }
            error => raise error
          } noraise {
            _ => fail("framing callback error was swallowed")
          }
        },
      )
    })
  })
}

///|
async test "HTTP line limit counts fragmented bytes including CR before LF" {
  @async.with_timeout(10000, () => {
    @async.with_task_group(group => {
      for length in [65536, 65537] {
        let value = "a".repeat(length - 4)
        let server = serve_raw_response(
          group,
          "HTTP/1.1 204 No Content\r\nX: " + value + "\r\n\r\n",
        )
        try
          with_response(
            exchange_test_request(server.local_addr().port.to_int()),
            exchange_test_transport(),
            scope => assert_eq(scope.header("X"), Some(value)),
          )
        catch {
          TransferError(kind~, ..) => {
            assert_eq(length, 65537)
            assert_eq(kind, ReceiveFailure)
          }
          error => raise error
        } noraise {
          _ => assert_eq(length, 65536)
        }
      }
    })
  })
}
