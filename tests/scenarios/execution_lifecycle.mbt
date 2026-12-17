///|
async fn wait_for_direct_child(
  label : String,
  wait : async () -> Int32,
) -> Int32 {
  @async.protect_from_cancel(() => {
    wait() catch {
      error =>
        fail("cleanup infrastructure: " + label + ": " + error.to_string())
    }
  })
}

///|
// An early normal exit is not a successful cancellation.
async fn cancel_pending_child(child : @process.Process, label : String) -> Bool {
  let pending = child.try_wait() is None
  child.cancel()
  let status = wait_for_direct_child(label, () => child.wait())
  pending &&
  child.try_wait() == Some(status) &&
  (if @async.platform is Windows { status != 0 } else { status == -9 })
}
