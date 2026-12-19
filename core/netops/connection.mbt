///|
priv enum Connection {
  Plain(@socket.Tcp)
  Secure(@tls.Tls, Connection)
}

///|
fn Connection::close(self : Connection) -> Unit {
  match self {
    Plain(socket) => socket.close()
    Secure(tls, inner) => {
      tls.close()
      inner.close()
    }
  }
}

///|
fn Connection::reader(self : Connection) -> &@io.BinaryReader {
  match self {
    Plain(socket) => socket as &@io.BinaryReader
    Secure(tls, _) => tls as &@io.BinaryReader
  }
}

///|
async fn Connection::write(self : Connection, bytes : BytesView) -> Unit {
  match self {
    Plain(socket) => socket.write(bytes)
    Secure(tls, _) => tls.write(bytes)
  }
}

///|
async fn Connection::secure(
  self : Connection,
  host : String,
  trust : @tls.TrustedRoot,
) -> Connection {
  // Close-delimited HTTPS bodies also accept peers that close the TCP stream.
  let tls = match self {
    Plain(socket) =>
      @tls.Tls::client(socket, host~, trust~, require_shutdown=false)
    Secure(tls, _) =>
      @tls.Tls::client(tls, host~, trust~, require_shutdown=false)
  }
  Secure(tls, self)
}

///|
pub fn ParsedUrl::socket_host(self : ParsedUrl) -> String raise TransferError {
  if self.ip_literal {
    let address = self.host[1:self.host.length() - 1].to_owned()
    guard address.contains(":") && !address.contains("%") else {
      raise transfer_error(ConnectionFailure, "invalid bracketed URL host")
    }
    address
  } else {
    self.host
  }
}

///|
pub fn ParsedUrl::socket_port(self : ParsedUrl) -> Int32 {
  self.port.unwrap_or(if self.scheme == "https" { 443 } else { 80 })
}

///|
async fn connect_endpoint(
  parsed : ParsedUrl,
  proxy : ParsedUrl?,
  trust : @tls.TrustedRoot,
  protocol? : @socket.IpProtocolPreference,
  dial? : DialTarget,
  keepalive? : KeepAlive,
) -> Connection {
  let hostname = parsed.socket_host()
  let port = parsed.socket_port()
  guard port >= 0 && port <= 65535 else {
    raise transfer_error(ConnectionFailure, "invalid URL port")
  }
  let base = match proxy {
    None => {
      let destination = dial.unwrap_or({
        host: hostname,
        port: port.to_uint16(),
      })
      let socket = @socket.Tcp::connect_to_host(
        destination.host,
        port=destination.port,
        protocol?,
      )
      errdefer socket.close()
      if keepalive is Some(config) {
        socket.enable_keepalive(
          idle_before_keep_alive=config.seconds,
          keep_alive_interval=config.seconds,
          keep_alive_count=config.probes,
        )
      }
      Plain(socket)
    }
    Some(proxy) => {
      let connection = connect_endpoint(
        proxy,
        None,
        trust,
        protocol?,
        keepalive?,
      )
      errdefer connection.close()
      // Read only the CONNECT headers here. Extra tunnel bytes must remain
      // in the underlying public TCP/TLS reader for the origin connection.
      let wire = HttpWire::new(connection, read_limit=1)
      let target = parsed.host + ":" + port.to_string()
      connection.write(
        @utf8.encode(
          "CONNECT " +
          target +
          " HTTP/1.1\r\nHost: " +
          proxy.endpoint +
          "\r\nUser-Agent: moonbit-http-client/1.1\r\nAccept-Encoding: gzip,identity\r\n\r\n",
        ),
      )
      let (response, _) = wire.response(Connect)
      guard response.code >= 200 && response.code < 300 else {
        raise transfer_error(ProxyFailure, "proxy connection failed")
      }
      connection
    }
  }
  errdefer base.close()
  if parsed.scheme == "https" {
    base.secure(hostname, trust)
  } else {
    base
  }
}

///|
async fn open_transport(
  target : ParsedUrl,
  transport : Transport,
  protocol? : @socket.IpProtocolPreference,
  ca_file? : String,
  dial? : DialTarget,
  keepalive? : KeepAlive,
) -> HttpWire {
  let timeout = transport.timeout(
    transport.connect_timeout_ms,
    "connection setup",
  )
  let result = @async.with_timeout_opt(timeout, () => {
    let connection = connect_endpoint(
      target,
      transport.proxy,
      if transport.verify_tls {
        if ca_file is Some(path) {
          @tls.CustomPemFile(path)
        } else {
          @tls.SystemRoot
        }
      } else {
        @tls.NoVerification
      },
      protocol?,
      dial?,
      keepalive?,
    )
    HttpWire::new(connection)
  }) catch {
    @tls.TlsError::_ as error =>
      raise transfer_error(TlsFailure, error.to_string())
    TransferError(..) as error => raise error
    error =>
      raise transfer_error(
        ConnectionFailure,
        "connection to \{target.origin()} failed: \{error}",
      )
  }
  match result {
    Some(wire) => wire
    None => raise timeout_error("connection setup", timeout)
  }
}
