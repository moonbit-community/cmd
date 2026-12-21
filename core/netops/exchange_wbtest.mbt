///|
fn exchange_test_transport() -> Transport {
  {
    proxy: None,
    verify_tls: true,
    connect_timeout_ms: 1000,
    idle_timeout_ms: 1000,
    deadline_ms: None,
  }
}

///|
fn exchange_test_request(port : Int32) -> Request {
  let target = parse_absolute_url("http://127.0.0.1:\{port}/") catch {
    _ => abort("invalid fixture URL")
  }
  {
    target,
    host: target.endpoint,
    request_method: Get,
    headers: [],
    body: EmptyBody,
    chunked: false,
  }
}

///|
async fn read_test_response(port : Int32) -> Int64 {
  with_response(exchange_test_request(port), exchange_test_transport(), scope => {
    let mut count = 0L
    for ;; {
      match scope.read() {
        Data(bytes) => count += bytes.length().to_int64()
        End => break
        Incomplete(_) => fail("fixture must have complete body framing")
      }
    }
    count
  })
}

///|
async test "response scope exposes the exact incomplete framing boundary and delivered bytes" {
  @async.with_timeout(10000, () => {
    @async.with_task_group(group => {
      for
        (body, expected, boundary) in [
          ("", b"", "size"),
          ("5\r\n", b"", "payload"),
          ("9\r\nhello", b"hello", "payload"),
          ("5\r\nhello", b"hello", "separator"),
          ("5\r\nhello\r\n", b"hello", "size"),
          ("5\r\nhello\r\n0\r\nX-Trailer: yes\r\n", b"hello", "trailers"),
        ] {
        let server = serve_raw_response(
          group,
          "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n" + body,
        )
        with_response(
          exchange_test_request(server.local_addr().port.to_int()),
          exchange_test_transport(),
          scope => {
            let delivered = Buffer()
            for ;; {
              match scope.read(max_len=2) {
                Data(bytes) => {
                  assert_true(bytes.length() <= 2)
                  delivered.write_bytesview(bytes)
                }
                End =>
                  fail(
                    "truncated fixture must retain an incomplete framing observation",
                  )
                Incomplete(actual) => {
                  let actual = match actual {
                    FixedPayload => "fixed"
                    ChunkPayload => "payload"
                    ChunkSizeLine => "size"
                    ChunkSeparatorBytes => "separator"
                    TrailerFields => "trailers"
                  }
                  assert_eq(actual, boundary)
                  assert_eq(delivered.to_bytes(), expected)
                  break
                }
              }
            }
          },
        )
      }
    })
  })
}

///|
async test "incomplete headers expose only complete fields without command acceptance policy" {
  @async.with_timeout(10000, () => {
    @async.with_task_group(group => {
      for
        wire in ["HTTP/1.1 200 OK\r\n", "HTTP/1.1 200 OK\r\nContent-Length: 9"] {
        let server = serve_raw_response(group, wire)
        with_response(
          exchange_test_request(server.local_addr().port.to_int()),
          exchange_test_transport(),
          scope => {
            assert_false(scope.head().complete)
            assert_eq(scope.head().code, 200)
            assert_eq(scope.head().fields, [])
          },
        )
      }
      for code in [200, 404] {
        let server = serve_raw_response(
          group,
          "HTTP/1.1 \{code} Result\r\nX-Complete: yes\r\nContent-Len",
        )
        with_response(
          exchange_test_request(server.local_addr().port.to_int()),
          exchange_test_transport(),
          scope => {
            let head = scope.head()
            assert_eq(head.code, code)
            assert_false(head.complete)
            assert_eq(head.fields, [http_header("X-Complete", "yes")])
          },
        )
      }
    })
  })
}

///|
async test "HEAD keeps final response metadata and advertises a length without reading a body" {
  @async.with_timeout(10000, () => {
    @async.with_task_group(group => {
      let server = serve_raw_response(
        group,
        "HTTP/1.1 100 Continue\r\nX-Interim: earlier\r\n\r\n" +
        "HTTP/1.1 200 OK\r\nContent-Length: 42\r\nX-Mode: a\r\nx-mode: b\r\n" +
        "Set-Cookie: id=1\r\nSet-Cookie: id=2\r\n\r\n",
      )
      let request = {
        ..exchange_test_request(server.local_addr().port.to_int()),
        request_method: Head,
      }
      with_response(request, exchange_test_transport(), scope => {
        let head = scope.head()
        assert_eq(head.framing, Bodyless)
        assert_eq(scope.content_length(), Some(42L))
        assert_eq(scope.header("x-interim"), None)
        assert_eq(scope.header("X-MoDe"), Some("a,b"))
        assert_eq(scope.header("Set-Cookie"), None)
        assert_eq(
          head.fields
          .filter(field => field.name == "Set-Cookie")
          .map(field => field.value),
          ["id=1", "id=2"],
        )
        guard scope.read() is End else {
          fail("HEAD must end before body bytes")
        }
      })
    })
  })
}

///|
priv suberror ExchangeConsumerFailure {
  ExchangeConsumerFailure
}

///|
async test "request and header failures retain completed upload byte counts" {
  @async.with_timeout(10000, () => {
    @async.with_task_group(group => {
      for declared in [8, 3] {
        let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
        group.add_defer(() => server.close())
        let received = group.spawn(() => {
          let connection = server.accept()
          defer connection.close()
          let text = @io.Utf8Reader(connection)
          while text.read_until("\r\n") is Some(line) && line != "" {
            ()
          }
          let bytes = connection.read_exactly(3)
          if declared == 3 {
            connection.write(b"invalid-status-line\r\n\r\n")
          }
          assert_true(connection.read() is None)
          bytes
        })
        let request = {
          ..exchange_test_request(server.local_addr().port.to_int()),
          request_method: Post,
          headers: [http_header("Content-Length", declared.to_string())],
          body: BytesBody(b"abc"),
        }
        let consume : async (ResponseScope) -> Unit = _ => {
          fail("invalid exchange reached the consumer")
        }
        try with_response(request, exchange_test_transport(), consume) catch {
          TransferError(kind~, context~, ..) => {
            assert_eq(
              kind,
              if declared == 8 {
                InputFailure
              } else {
                ReceiveFailure
              },
            )
            assert_eq(
              context,
              Some(
                failure_context(
                  if declared == 8 {
                    Request
                  } else {
                    ResponseHeaders
                  },
                  sent_bytes=3L,
                ),
              ),
            )
          }
          error => raise error
        } noraise {
          _ => fail("invalid exchange succeeded")
        }
        assert_eq(received.wait(), b"abc")
      }
    })
  })
}

///|
async test "body read errors retain framing and delivered byte counts" {
  @async.with_timeout(10000, () => {
    @async.with_task_group(group => {
      let server = serve_raw_response(
        group, "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nhello\r\n0\r\nbad trailer\r\n\r\n",
      )
      with_response(
        exchange_test_request(server.local_addr().port.to_int()),
        exchange_test_transport(),
        scope => {
          let body = Buffer()
          try {
            for ;; {
              match scope.read(max_len=2) {
                Data(bytes) => body.write_bytesview(bytes)
                _ => fail("malformed trailer must fail")
              }
            }
          } catch {
            TransferError(kind~, context~, ..) => {
              assert_eq(kind, ReceiveFailure)
              assert_eq(
                context,
                Some(
                  failure_context(
                    ResponseBody,
                    framing=Chunked,
                    received_bytes=5L,
                  ),
                ),
              )
            }
            error => raise error
          }
          assert_eq(body.to_bytes(), b"hello")
        },
      )
    })
  })
}

///|
priv enum ConsumerExit {
  Return
  Close
  Fail
  CancelRead
}

///|
async test "response scope closes the connection on return error and cancellation" {
  @async.with_timeout(10000, () => {
    @async.with_task_group(group => {
      for mode in [ConsumerExit::Return, Close, Fail, CancelRead] {
        let changed = @cond_var.Cond()
        let closed = Ref(false)
        let escaped : Ref[ResponseScope?] = Ref(None)
        let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
        group.add_defer(() => server.close())
        group.spawn_bg(no_wait=true, () => {
          server.run_forever(connection => {
            let text = @io.Utf8Reader(connection)
            while text.read_until("\r\n") is Some(line) && line != "" {
              ()
            }
            connection.write(b"HTTP/1.1 200 OK\r\nContent-Length: 1\r\n\r\n")
            assert_true(connection.read() is None)
            closed.val = true
            changed.signal()
          })
        })
        let task = group.spawn(() => {
          @async.handle_cancellation(() => {
            with_response(
              exchange_test_request(server.local_addr().port.to_int()),
              exchange_test_transport(),
              scope => {
                escaped.val = Some(scope)
                changed.signal()
                match mode {
                  Return => ()
                  Close => scope.close()
                  Fail => raise ExchangeConsumerFailure
                  CancelRead => {
                    ignore(scope.read())
                    fail("cancelled read returned normally")
                  }
                }
              },
            ) catch {
              ExchangeConsumerFailure => ()
              error => raise error
            }
          })
        })
        while escaped.val is None {
          changed.wait()
        }
        if mode is CancelRead {
          task.cancel()
        }
        ignore(task.wait())
        while !closed.val {
          changed.wait()
        }
        try escaped.val.unwrap().read() catch {
          TransferError(kind~, ..) => assert_eq(kind, ReceiveFailure)
          error => raise error
        } noraise {
          _ => fail("an escaped response scope must already be closed")
        }
      }
    })
  })
}

///|
async test "resumed ranges require decimal byte positions and a consistent span" {
  @async.with_timeout(10000, () => {
    @async.with_task_group(group => {
      for
        (value, valid) in [
          ("bytes 003-005/006", true),
          ("bytes +3-5/6", false),
          ("Bytes 3-5/*", true),
          ("bytes 3-0x5/6", false),
          ("bytes 3-5/1_0", false),
          ("bytes 3-5/9223372036854775808", false),
          ("bytes 3-6/7", false),
        ] {
        let server = serve_raw_response(
          group,
          "HTTP/1.1 206 Partial Content\r\nContent-Range: \{value}\r\nContent-Length: 3\r\n\r\nabc",
        )
        with_response(
          exchange_test_request(server.local_addr().port.to_int()),
          exchange_test_transport(),
          scope => {
            try scope.resumed_range(Some(3L)) catch {
              TransferError(kind~, ..) => {
                assert_false(valid, msg=value)
                assert_eq(kind, ProtocolFailure)
              }
            } noraise {
              result => {
                assert_true(valid, msg=value)
                assert_eq(result, (3L, Some(3L)))
              }
            }
          },
        )
      }
    })
  })
}
