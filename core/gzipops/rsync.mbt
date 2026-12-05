///|
const RSYNC_WINDOW : Int32 = 4096

///|
priv struct RsyncWindow {
  bytes : FixedArray[Byte]
  mut next : Int32
  mut sum : Int32
  mut wait : Int32
}

///|
fn RsyncWindow::new() -> RsyncWindow {
  {
    bytes: FixedArray::make(RSYNC_WINDOW, b'\x00'),
    next: 0,
    sum: 0,
    wait: RSYNC_WINDOW,
  }
}

///|
/// Consume through the first selected window end, or through the entire view.
fn RsyncWindow::boundary(self : RsyncWindow, input : BytesView) -> Int32? {
  for i, byte in input {
    self.sum += byte.to_int() - self.bytes[self.next].to_int()
    self.bytes[self.next] = byte
    self.next = (self.next + 1) & (RSYNC_WINDOW - 1)
    if self.wait > 0 {
      self.wait -= 1
    } else if (self.sum & (RSYNC_WINDOW - 1)) == 0 {
      // GNU finishes the current DEFLATE token at a hit. The streaming
      // encoder exposes byte boundaries. Keep dense hits one maximum match
      // apart so constant input does not force a new block at every byte.
      self.wait = 257
      return Some(i + 1)
    }
  }
  None
}
