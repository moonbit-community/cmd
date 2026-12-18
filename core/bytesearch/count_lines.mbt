///|
/// Count lines containing this literal. The literal must not contain `term`.
/// Pair-filter vectors and needle metadata stay live across all record hits.
pub fn Finder::count_lines(
  self : Finder,
  hay : FixedArray[Byte],
  start : Int32,
  end : Int32,
  term : Byte,
) -> Int64 {
  let needle = self.needle
  let n = needle.length()
  let limit = end - n + 1
  let mut pos = start
  let mut count = 0L
  if n >= 2 && limit - start >= 2 * LANES {
    let i1 = self.i1
    let i2 = self.i2
    let v1 = @simd.i8x16_splat(needle[i1])
    let v2 = @simd.i8x16_splat(needle[i2])
    while pos + 2 * LANES <= limit {
      let a = pair_candidates(hay, pos + i1, pos + i2, v1, v2)
      let b = pair_candidates(hay, pos + LANES + i1, pos + LANES + i2, v1, v2)
      let block_start = pos
      pos += 2 * LANES
      if @simd.v128_any_true(@simd.v128_or_(a, b)) {
        let mut mask = @simd.i8x16_bitmask(a) |
          (@simd.i8x16_bitmask(b) << LANES)
        while mask != 0 {
          let at = block_start + mask.ctz()
          if matches_at(needle, hay, at) {
            count += 1L
            let boundary = memchr(term, hay, at + n, end)
            if boundary < 0 {
              return count
            }
            pos = boundary + 1
            break
          }
          mask = mask & (mask - 1)
        }
      }
    }
  }
  while pos < end {
    let at = self.find(hay, pos, end)
    if at < 0 {
      break
    }
    count += 1L
    let boundary = memchr(term, hay, at + n, end)
    if boundary < 0 {
      break
    }
    pos = boundary + 1
  }
  count
}
