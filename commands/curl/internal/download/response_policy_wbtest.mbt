///|
test "curl redirected stdin requires rewind only after payload was sent" {
  require_replayable_redirect(StdinBody, 0L)
  require_replayable_redirect(EmptyBody, 3L)
  require_replayable_redirect(FileBody("reopenable"), 3L)
  try require_replayable_redirect(StdinBody, 3L) catch {
    @netops.TransferError(kind~, context~, ..) => {
      assert_eq(kind, RewindFailure)
      assert_eq(context, Some(failure_context(Request)))
    }
  } noraise {
    _ => fail("a consumed redirected stdin must require rewind")
  }
}

///|
async test "curl accepts EOF after a partial first field without delivering body bytes" {
  @async.with_timeout(10000, () => {
    @async.with_task_group(group => {
      let server = serve_raw_response(group, "HTTP/1.1 200 OK\r\nContent-Len")
      let result = transfer(
        "http://127.0.0.1:\{server.addr.port()}/",
        DiscardOutput,
        options(),
      )
      assert_eq(result.received, 0L)
    })
  })
}

///|
async test "curl rejects incomplete chunk framing and counts only delivered bytes" {
  @async.with_timeout(10000, () => {
    @async.with_task_group(group => {
      for
        (body, delivered) in [
          ("", 0L),
          ("5\r\n", 0L),
          ("9\r\nhello", 5L),
          ("5\r\nhello", 5L),
          ("5\r\nhello\r\n", 5L),
          ("5\r\nhello\r\n0\r\nX-Trailer: yes\r\n", 5L),
        ] {
        let server = serve_raw_response(
          group,
          "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n" + body,
        )
        try
          transfer(
            "http://127.0.0.1:\{server.addr.port()}/",
            DiscardOutput,
            options(),
          )
        catch {
          @netops.TransferError(kind~, context~, ..) => {
            assert_eq(kind, PartialBodyFailure)
            assert_eq(
              context,
              Some(
                failure_context(
                  ResponseBody,
                  framing=Chunked,
                  received_bytes=delivered,
                ),
              ),
            )
          }
          error => raise error
        } noraise {
          _ => fail("curl accepted an incomplete chunked body")
        }
      }
    })
  })
}

///|
async test "curl lazy files distinguish failed empty bodies from successful empty responses" {
  @async.with_timeout(10000, () => {
    @async.with_task_group(group => {
      let directory = @fs.tmpdir(prefix="netops-curl-lazy-")
      defer @async.protect_from_cancel(() => {
        @fs.rmdir(directory, recursive=true)
      })
      for
        (name, response, success) in [
          ("failed", "HTTP/1.1 200 OK\r\nContent-Length: 9\r\n\r\n", false),
          ("empty", "HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n", true),
          ("header-eof", "HTTP/1.1 200 OK\r\nContent-Len", true),
        ] {
        let path = directory + "/" + name
        let server = serve_raw_response(group, response)
        let actual_success = try
          transfer(
            "http://127.0.0.1:\{server.addr.port()}/",
            FileOutput(
              path~,
              mode=Truncate,
              content_disposition=false,
              remove_on_error=false,
            ),
            options(),
          )
        catch {
          @netops.TransferError(kind~, context~, ..) => {
            assert_eq(kind, PartialBodyFailure)
            assert_eq(
              context,
              Some(failure_context(ResponseBody, framing=FixedLength(9L))),
            )
            false
          }
          error => raise error
        } noraise {
          _ => true
        }
        assert_eq(actual_success, success)
        assert_eq(@fs.exists(path), success)
        if success {
          assert_eq(@fs.read_file(path).binary(), b"")
        }
      }
    })
  })
}
