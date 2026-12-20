///|
async test "conditional requests and response ETags preserve opaque field octets" {
  @async.with_timeout(5000, () => {
    @async.with_task_group(group => {
      let dir = @fs.tmpdir(prefix="curl-etag-octets")
      defer @async.protect_from_cancel(() => @fs.rmdir(dir, recursive=true))
      let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
      group.add_defer(() => server.close())
      let received = @buffer.Buffer()
      group.spawn_bg(no_wait=true, () => {
        server.run_forever((connection, _) => {
          while connection.read_some() is Some(chunk) {
            received.write_bytesview(chunk)
            if received.to_bytes().has_suffix(b"\r\n\r\n") {
              break
            }
          }
          connection.write(
            b"HTTP/1.1 200 OK\r\nETag: \tW/\"\x81\xff\" \t\r\nContent-Length: 0\r\n\r\n",
          )
        })
      })
      let options = default_options()
      options.global.silent = true
      options.no_proxy = Some("*")
      options.etag_compare = Some(dir + "/in")
      options.etag_save = Some(dir + "/out")
      options.outputs.push(Discard)
      options.urls.push("http://127.0.0.1:\{server.addr.port()}/resource")
      @fs.write_file(dir + "/in", b"W/\r\n\x00\"\xfe\"")
      assert_eq(run(options), 0)
      assert_true(
        received.to_bytes().find(b"\r\nIf-None-Match: W/\"\xfe\"\r\n")
        is Some(_),
      )
      assert_eq(@fs.read_file(dir + "/out").binary(), b"W/\"\x81\xff\"\n")
    })
  })
}

///|
async test "a renamed ETag file remains the target and a shorter update preserves both files" {
  if @async.platform is Windows {
    return
  }
  let dir = @fs.tmpdir(prefix="curl-etag-rename")
  defer @async.protect_from_cancel(() => @fs.rmdir(dir, recursive=true))
  let path = dir + "/tag"
  let moved = dir + "/moved"
  @fs.write_file(path, b"x")
  let output = EntityTagOutput::open(path, default_options()).unwrap()
  defer output.close()
  @fs.rename(path, moved)
  @fs.write_file(path, b"replacement")
  output.header(b"ETag: \"longer\"\r\n")
  assert_eq(@fs.read_file(moved).binary(), b"\"longer\"\n")
  try output.header(b"ETag: \"x\"\r\n") catch {
    @netops.TransferError(kind=OutputFailure, ..) => ()
    error => raise error
  } noraise {
    _ => fail("expected a shorter ETag to require open-file truncation")
  }
  assert_eq(@fs.read_file(moved).binary(), b"\"longer\"\n")
  assert_eq(@fs.read_file(path).binary(), b"replacement")
}
