///|
async fn serve_raw_response(
  group : @async.TaskGroup,
  response : String,
) -> @socket.TcpServer {
  serve_raw_bytes_response(group, @utf8.encode(response))
}

///|
async fn serve_raw_bytes_response(
  group : @async.TaskGroup,
  response : Bytes,
  requests? : Array[String],
) -> @socket.TcpServer {
  let ready : @async.Queue[@socket.TcpServer] = @async.Queue(kind=Unbounded)
  group.spawn_bg(no_wait=true, () => {
    let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
    defer server.close()
    ready.put(server)
    server.run_forever(connection => {
      let request = StringBuilder()
      while @io.Utf8Reader(connection).read_until("\r\n") is Some(line) &&
            line != "" {
        request.write_string(line + "\r\n")
      }
      if requests is Some(requests) {
        requests.push(request.to_string())
      }
      if !response.is_empty() {
        connection.write(response)
      }
    })
  })
  ready.get()
}
