///|
pub fn oracle_request_name(request : @http.Request) -> String {
  match request.meth {
    Get => "GET"
    Head => "HEAD"
    Post => "POST"
    Put => "PUT"
    Delete => "DELETE"
    Connect => "CONNECT"
    Options => "OPTIONS"
    Trace => "TRACE"
    Patch => "PATCH"
  }
}

///|
/// The fixture owns the listener for the duration of this task. Close it at
/// this boundary on cancellation or error, independently of nested handlers.
pub async fn run_http_fixture(server : @http.Server) -> Unit {
  defer server.close()
  server.run_forever() <| ((request, body, connection) => {
    if serve_transfer_fixture(request, connection) {
      return
    }
    match request.path {
      "/auth-rejected" =>
        connection
        ..send_response(401, "Unauthorized", extra_headers={
          "WWW-Authenticate": "Basic realm=\"fixture\"",
          "Content-Length": "0",
        })
        .end_response()
      "/auth-cookie-challenge" if request.headers.get("Authorization") is None =>
        connection
        ..send_response(401, "Unauthorized", extra_headers={
          "WWW-Authenticate": "Basic realm=\"fixture\"",
          "Content-Length": "0",
        })
        .end_response()
      "/auth-cookie" | "/auth-cookie-challenge" => {
        let response = "auth=" +
          request.headers.get("Authorization").unwrap_or("") +
          "\ncookie=" +
          request.headers.get("Cookie").unwrap_or("") +
          "\n"
        connection
        ..send_response(200, "OK", extra_headers={
          "Content-Length": response.length().to_string(),
        })
        ..write(response)
        .end_response()
      }
      "/set-cookie" | "/set-cookie-path" | "/set-cookie-domain" => {
        let cookie = match request.path {
          "/set-cookie-path" => @http.Cookie("sid", "fixture", path="/private")
          "/set-cookie-domain" =>
            @http.Cookie("sid", "fixture", path="/", domain="example.invalid")
          _ => @http.Cookie("sid", "fixture", path="/")
        }
        connection
        ..send_response(
          302,
          "Found",
          extra_headers={ "Location": "/auth-cookie", "Content-Length": "0" },
          cookies=[cookie],
        )
        .end_response()
      }
      "/cross-cookie" =>
        connection
        ..send_response(302, "Found", extra_headers={
          "Location": "http://localhost:\{server.addr.port()}/auth-cookie",
          "Content-Length": "0",
        })
        .end_response()
      "/content-gzip" => {
        // gzip member containing "hello", independent of the product decoder.
        let bytes = b"\x1f\x8b\x08\x00\x00\x00\x00\x00\x00\x03\xcb\x48\xcd\xc9\xc9\x07\x00\x86\xa6\x10\x36\x05\x00\x00\x00"
        connection.send_response(200, "OK", extra_headers={
          "Content-Encoding": "gzip",
          "Content-Length": bytes.length().to_string(),
        })
        connection..write(bytes).end_response()
      }
      "/linked-page" => {
        let html = "<a href='/fixed'>hello</a><img src='/second'>"
        connection.send_response(200, "OK", extra_headers={
          "Content-Type": "text/html",
          "Content-Length": html.length().to_string(),
        })
        connection..write(html).end_response()
      }
      "/multipart-fields" => {
        let content = body.read_all().text()
        let valid = request.headers
          .get("Content-Type")
          .unwrap_or("")
          .has_prefix("multipart/form-data; boundary=") &&
          content.contains("name=\"label\"\r\n\r\n@literal\r\n") &&
          content.contains("name=\"item\"; filename=\"payload.txt\"\r\n") &&
          content.contains("\r\n\r\nfile bytes\r\n")
        let response = if valid { "ok" } else { "no" }
        connection.send_response(200, "OK", extra_headers={
          "Content-Length": "2",
        })
        connection..write(response).end_response()
      }
      "/fixed" | "/named.txt" => {
        connection.send_response(200, "OK", extra_headers={
          "Content-Length": "5",
        })
        if request.meth == @http.Head {
          connection.end_response()
        } else {
          connection..write("hello").end_response()
        }
      }
      "/second" => {
        connection.send_response(200, "OK", extra_headers={
          "Content-Length": "5",
        })
        connection..write("world").end_response()
      }
      "/redirect" =>
        connection
        ..send_response(302, "Found", extra_headers={
          "Location": "/fixed",
          "Content-Length": "0",
        })
        .end_response()
      "/chunked" => {
        connection.send_response(200, "OK")
        connection..write("slow-").flush()
        @async.sleep(5)
        connection..write("stream").end_response()
      }
      "/method-redirect" =>
        connection
        ..send_response(302, "Found", extra_headers={
          "Location": "/request",
          "Content-Length": "0",
        })
        .end_response()
      "/chain-1" | "/chain-2" =>
        connection
        ..send_response(302, "Found", extra_headers={
          "Location": if request.path == "/chain-1" {
            "/chain-2"
          } else {
            "/fixed"
          },
          "Content-Length": "0",
        })
        .end_response()
      "/redirect-301"
      | "/redirect-302"
      | "/redirect-303"
      | "/redirect-307"
      | "/redirect-308" => {
        let status = @string.parse_int(request.path[10:])
        let reason = match status {
          301 => "Moved Permanently"
          302 => "Found"
          303 => "See Other"
          307 => "Temporary Redirect"
          _ => "Permanent Redirect"
        }
        connection
        ..send_response(status, reason, extra_headers={
          "Location": "/echo-body",
          "Content-Length": "0",
        })
        .end_response()
      }
      "/loop-a" | "/loop-b" =>
        connection
        ..send_response(302, "Found", extra_headers={
          "Location": if request.path == "/loop-a" {
            "/loop-b"
          } else {
            "/loop-a"
          },
          "Content-Length": "0",
        })
        .end_response()
      "/redirect-explicit" =>
        connection
        ..send_response(302, "Found", extra_headers={
          "Location": "/echo",
          "Content-Length": "0",
        })
        .end_response()
      "/echo" => {
        let content = body.read_all().binary()
        let response = @utf8.encode(oracle_request_name(request) + ":") +
          content
        connection.send_response(200, "OK", extra_headers={
          "Content-Length": response.length().to_string(),
        })
        connection..write(response).end_response()
      }
      "/echo-body" => {
        let content = body.read_all().binary()
        connection.send_response(200, "OK", extra_headers={
          "Content-Length": content.length().to_string(),
        })
        connection..write(content).end_response()
      }
      "/request" => {
        let content = body.read_all().text()
        let marker = request.headers.get("X-Marker").unwrap_or("")
        let response = "\{oracle_request_name(request)}:\{marker}:\{content}"
        connection.send_response(200, "OK", extra_headers={
          "Content-Length": response.length().to_string(),
        })
        connection..write(response).end_response()
      }
      "/cross-origin-target" => {
        let authorization = if request.headers.get("Authorization") is None {
          "clean"
        } else {
          "leaked"
        }
        let payload = body.read_all().text()
        let response = "\{oracle_request_name(request)}:\{authorization}:\{payload}"
        connection.send_response(200, "OK", extra_headers={
          "Content-Length": response.length().to_string(),
        })
        connection..write(response).end_response()
      }
      "/wget-request-connection" => {
        let value = request.headers.get("Connection").unwrap_or("<absent>")
        connection.send_response(200, "OK", extra_headers={
          "Content-Length": value.length().to_string(),
        })
        connection..write(value).end_response()
        connection.close()
      }
      "/wget-request-headers" => {
        let agent = request.headers.get("User-Agent").unwrap_or("<absent>")
        let referer = request.headers.get("Referer").unwrap_or("<absent>")
        let result = @utf8.encode(agent + "\n" + referer + "\n")
        connection.send_response(200, "OK", extra_headers={
          "Content-Length": result.length().to_string(),
        })
        connection..write(result).end_response()
      }
      path if path.has_prefix("/wget-probe-") => {
        let status = match path {
          "/wget-probe-405" => 405
          "/wget-probe-500" => 500
          "/wget-probe-501" => 501
          _ => 200
        }
        let code = if request.meth is Head { status } else { 200 }
        let reason = match code {
          405 => "Method Not Allowed"
          500 => "Internal Server Error"
          501 => "Not Implemented"
          _ => "OK"
        }
        let data = "body\n"
        connection.send_response(code, reason, extra_headers={
          "Content-Length": data.length().to_string(),
          "Content-Type": "text/plain",
        })
        if !(request.meth is Head) {
          connection.write(data)
        }
        connection.end_response()
      }
      "/method-check" => {
        let expected = request.headers.get("X-Expected").unwrap_or("")
        let accepted = oracle_request_name(request) == expected
        connection
        ..send_response(
          if accepted {
            200
          } else {
            400
          },
          if accepted {
            "OK"
          } else {
            "Bad Request"
          },
          extra_headers={ "Content-Length": "0" },
        )
        .end_response()
      }
      target if target.has_prefix("/request-target?") => {
        let response = @utf8.encode(
          oracle_request_name(request) +
          " " +
          target +
          " " +
          request.headers.get("User-Agent").unwrap_or(""),
        )
        connection.send_response(200, "OK", extra_headers={
          "Content-Length": response.length().to_string(),
        })
        connection..write(response).end_response()
      }
      path if path == "/request-data" || path.has_prefix("/request-data?") => {
        let content = body.read_all().binary()
        let accept = request.headers.get("Accept").unwrap_or("<absent>")
        let content_type = request.headers
          .get("Content-Type")
          .unwrap_or("<absent>")
        let response = @utf8.encode(
            "\{oracle_request_name(request)} \{path}\n\{accept}\n\{content_type}\n",
          ) +
          content
        connection.send_response(200, "OK", extra_headers={
          "Content-Length": response.length().to_string(),
        })
        connection..write(response).end_response()
      }
      path if path.has_prefix("/referer-start") || path == "/referer-next" =>
        connection
        ..send_response(302, "Found", extra_headers={
          "Location": if path == "/referer-next" {
            "/referer"
          } else if path == "/referer-start-chain" {
            "/referer-next"
          } else {
            "/referer"
          },
          "Content-Length": "0",
        })
        .end_response()
      "/referer" => {
        let value = request.headers.get("Referer").unwrap_or("<absent>")
        let base = "http://" + request.headers.get("Host").unwrap_or("")
        let response = @utf8.encode(
          match value.strip_prefix(base + "/") {
            Some(path) => "<origin>/" + path.to_owned()
            None => value
          },
        )
        connection.send_response(200, "OK", extra_headers={
          "Content-Length": response.length().to_string(),
        })
        connection..write(response).end_response()
      }
      "/inspect" => {
        let content = body.read_all().binary()
        let marker = request.headers.get("X-Marker").unwrap_or("")
        let response = @utf8.encode(
            oracle_request_name(request) + ":" + marker + ":",
          ) +
          content
        connection.send_response(200, "OK", extra_headers={
          "Content-Length": response.length().to_string(),
        })
        connection..write(response).end_response()
      }
      target if target == "/path-echo" ||
        target.has_prefix("/path-echo/") ||
        target.has_prefix("/path-echo?") => {
        let response = @utf8.encode(target)
        connection.send_response(200, "OK", extra_headers={
          "Content-Length": response.length().to_string(),
        })
        connection..write(response).end_response()
      }
      "/path-redirect-relative"
      | "/path-redirect-absolute"
      | "/path-redirect-scheme" => {
        let location = match request.path {
          "/path-redirect-absolute" =>
            "http://127.0.0.1:" +
            server.addr.port().to_string() +
            "/path-echo/a/../b"
          "/path-redirect-scheme" =>
            "//127.0.0.1:" +
            server.addr.port().to_string() +
            "/path-echo/a/../b"
          _ => "/path-echo/a/../b"
        }
        connection
        ..send_response(302, "Found", extra_headers={
          "Content-Length": "0",
          "Location": location,
        })
        .end_response()
      }
      "/range-redirect" =>
        connection
        ..send_response(302, "Found", extra_headers={
          "Location": "/range-fields",
          "Content-Length": "0",
        })
        .end_response()
      "/range-fields" => {
        let range = request.headers.get("Range").unwrap_or("<absent>")
        let content_range = request.headers
          .get("Content-Range")
          .unwrap_or("<absent>")
        let response = @utf8.encode(
            oracle_request_name(request) +
            "\n" +
            range +
            "\n" +
            content_range +
            "\n",
          ) +
          body.read_all().binary()
        connection.send_response(200, "OK", extra_headers={
          "Content-Length": response.length().to_string(),
          "X-Range": range,
          "X-Content-Range": content_range,
        })
        if request.meth == @http.Head {
          connection.end_response()
        } else {
          connection..write(response).end_response()
        }
      }
      "/range" => {
        let ranged = request.headers.get("Range") == Some("bytes=3-")
        let content = if ranged { "lo" } else { "hello" }
        if ranged {
          connection.send_response(206, "OK", extra_headers={
            "Content-Length": content.length().to_string(),
            "Content-Range": "bytes 3-4/5",
          })
        } else {
          connection.send_response(200, "OK", extra_headers={
            "Content-Length": content.length().to_string(),
          })
        }
        connection..write(content).end_response()
      }
      "/range-ignore" => {
        connection.send_response(200, "OK", extra_headers={
          "Content-Length": "5",
        })
        connection..write("hello").end_response()
      }
      "/conditional" =>
        if request.headers.get("If-Modified-Since") is Some(_) {
          connection
          ..send_response(304, "Not Modified", extra_headers={
            "Content-Length": "0",
          })
          .end_response()
        } else {
          connection.send_response(200, "OK", extra_headers={
            "Content-Length": "5",
          })
          connection..write("fresh").end_response()
        }
      "/not-modified" =>
        connection
        ..send_response(304, "Not Modified", extra_headers={
          "Content-Length": "0",
        })
        .end_response()
      "/partial" => {
        connection.send_response(200, "OK", extra_headers={
          "Content-Length": "9",
        })
        connection..write("abc").flush()
        connection.close()
      }
      "/unauthorized" | "/forbidden" | "/busy" | "/server-error" => {
        let (status, reason) = match request.path {
          "/unauthorized" => (401, "Unauthorized")
          "/forbidden" => (403, "Forbidden")
          "/busy" => (429, "Too Many Requests")
          _ => (500, "Internal Server Error")
        }
        connection
        ..send_response(status, reason, extra_headers={ "Content-Length": "0" })
        .end_response()
      }
      "/named-header" | "/named" => {
        connection.send_response(200, "OK", extra_headers={
          "Content-Length": "5",
          "Content-Disposition": "attachment; filename=fixture.txt",
        })
        connection..write("hello").end_response()
      }
      "/named-encoded" => {
        connection.send_response(200, "OK", extra_headers={
          "Content-Length": "5",
          "Content-Disposition": "attachment; filename*=UTF-8''encoded.txt",
        })
        connection..write("hello").end_response()
      }
      "/named-partial" => {
        connection.send_response(200, "OK", extra_headers={
          "Content-Length": "9",
          "Content-Disposition": "attachment; filename=partial.txt",
        })
        connection..write("abc").flush()
        connection.close()
      }
      "/one" | "/two" => {
        let content = if request.path == "/one" { "one" } else { "two" }
        connection.send_response(200, "OK", extra_headers={
          "Content-Length": "3",
        })
        connection..write(content).end_response()
      }
      "/stall" => {
        @async.sleep(200)
        connection..send_response(200, "OK").end_response()
      }
      "/body-stall" => {
        connection.send_response(200, "OK", extra_headers={
          "Content-Length": "5",
        })
        connection.flush()
        @async.sleep(200)
        connection..write("later").end_response()
      }
      "/missing" =>
        connection
        ..send_response(404, "Not Found", extra_headers={
          "Content-Length": "0",
        })
        .end_response()
      _ =>
        connection
        ..send_response(400, "Bad Request", extra_headers={
          "Content-Length": "0",
        })
        .end_response()
    }
  })
}

///|
pub async fn run_http_fixture_process() -> Unit {
  let server = @http.Server(@socket.Addr::parse("0.0.0.0:0"))
  @stdio.stdout.write(server.addr.port().to_string() + "\n")
  run_http_fixture(server)
}

///|
/// Startup owns the child until its endpoint has been accepted. Every failed
/// exit, including external cancellation, waits for protected cleanup; a cleanup
/// error retains the startup diagnostic and cannot become semantic evidence.
async fn[X] await_fixture_startup(
  label : String,
  timeout_ms : Int32,
  startup : async () -> X,
  cleanup : async () -> Unit,
) -> X {
  let completed = Ref(false)
  let failure : Ref[String?] = Ref(None)
  defer (if !completed.val {
    @async.protect_from_cancel(() => {
      cleanup() catch {
        error =>
          fail(
            failure.val.unwrap_or(label + " fixture startup cancelled") +
            "; direct child cleanup failed: " +
            error.to_string(),
          )
      }
    })
  })
  let result = try @async.with_timeout_opt(timeout_ms, startup) catch {
    error => Err(error)
  } noraise {
    value => Ok(value)
  }
  match result {
    Ok(Some(value)) => {
      completed.val = true
      value
    }
    Ok(None) => {
      let detail = label + " fixture startup deadline exceeded"
      failure.val = Some(detail)
      fail(detail)
    }
    Err(error) => {
      failure.val = Some(
        label + " fixture startup failed: " + error.to_string(),
      )
      raise error
    }
  }
}

///|
fn fixture_port(label : String, text : String) -> Int32 raise {
  let port = @string.parse_int(text.trim().to_owned()) catch {
    error =>
      fail(label + " fixture reported an invalid port: " + error.to_string())
  }
  guard port > 0 && port <= 65535 else {
    fail(label + " fixture reported an out-of-range port: " + port.to_string())
  }
  port
}

///|
pub async fn spawn_http_fixture_process(
  group : @async.TaskGroup[Unit],
  timeout_ms~ : Int32 = 2000,
) -> (@process.Process, @process.ReadFromProcess, String) {
  let (port_reader, port_writer) = @process.read_from_process()
  let handed_off = Ref(false)
  defer (if !handed_off.val { port_reader.close() })
  let program = @env.args()[0]
  let process = spawn(
    group,
    program,
    ["--http-fixture-server"],
    stdout=port_writer,
    no_console_window=true,
    no_wait=true,
  )
  let port = await_fixture_startup(
    "HTTP",
    timeout_ms,
    () => {
      let line = port_reader.read_until("\n")
      guard line is Some(line) else {
        fail("HTTP fixture closed before reporting a port")
      }
      fixture_port("HTTP", line)
    },
    () => {
      process.cancel()
      ignore(process.wait())
    },
  )
  handed_off.val = true
  (process, port_reader, "http://127.0.0.1:\{port}")
}

///|
pub async fn spawn_https_fixture_process(
  group : @async.TaskGroup[Unit],
  root : String,
  fixture_directory~ : String = "tests/fixtures/http",
  timeout_ms~ : Int32 = 2000,
) -> (@process.Process, String) {
  let cert = @fs.realpath(fixture_directory + "/cert.pem")
  let key = @fs.realpath(fixture_directory + "/key.pem")
  let fixture_root = @fs.realpath(fixture_directory)
  let log = @path.Path(root).join(Path("https.log")).to_string()
  let output = @process.redirect_to_file(log)
  let process = spawn(
    group,
    "openssl",
    ["s_server", "-accept", "127.0.0.1:0", "-cert", cert, "-key", key, "-WWW"],
    cwd=fixture_root,
    stdout=output,
    stderr=output,
    no_console_window=true,
    no_wait=true,
  )
  let url = await_fixture_startup(
    "HTTPS",
    timeout_ms,
    () => {
      while true {
        if @fs.exists(log) {
          let text = @fs.read_file(log).text()
          if text.find("ACCEPT ") is Some(index) {
            let suffix = text[index + 7:].to_owned()
            // Wait for the complete line before validating a log still being
            // written by the TLS fixture process.
            if suffix.find("\n") is Some(end) {
              let line = suffix[:end].trim().to_owned()
              guard line.rev_find(":") is Some(colon) else {
                fail("HTTPS fixture reported an invalid listening address")
              }
              let port = fixture_port("HTTPS", line[colon + 1:].to_owned())
              return "https://127.0.0.1:\{port}"
            }
          }
        }
        @async.sleep(10)
      } nobreak {
        fail("HTTPS fixture startup ended without an endpoint")
      }
    },
    () => {
      process.cancel()
      ignore(process.wait())
    },
  )
  (process, url)
}
