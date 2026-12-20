///|
async fn check_allowed_network_policy(
  run : PolicyRun,
  failures : Array[String],
) -> Unit {
  @async.with_task_group <| group => {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    group.add_defer(() => server.close())
    group.spawn_bg(no_wait=true) <| () => {
      server.run_forever() <| ((_, connection) => {
        connection.send_response(200, "OK", extra_headers={
          "Content-Length": "14",
        })
        connection..write(b"policy-net-ok\n").end_response()
      })
    }
    let url = "http://127.0.0.1:\{server.local_addr().port}/allowed"
    let curl = run.invoke("net-local.json", "curl", ["-s", url])
    let wget = run.invoke("net-local.json", "wget", ["-qO-", url])
    record_result(
      stdout_is(curl, b"policy-net-ok\n"),
      "curl: local network policy did not allow the configured endpoint",
      failures,
    )
    record_result(
      stdout_is(wget, b"policy-net-ok\n"),
      "wget: local network policy did not allow the configured endpoint",
      failures,
    )
  }
}
