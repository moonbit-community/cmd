///|
priv enum GroupKind {
  Unchanged
  Old
  New
  Changed
}

///|
priv struct GroupRange {
  old_start : Int32
  old_end : Int32
  new_start : Int32
  new_end : Int32
}

///|
fn EditScript::each_group(
  self : EditScript,
  old_len : Int32,
  new_len : Int32,
  options : CompareOptions,
  visit : (GroupKind, GroupRange) -> Unit,
) -> Unit {
  let mut old_end = self.prefix
  let mut new_end = self.prefix
  let mut shown_old = 0
  let mut shown_new = 0
  let mut i = 0
  while i < self.changes.length() {
    if self.changes[i] is Equal(_) {
      old_end += 1
      new_end += 1
      i += 1
      continue
    }
    let old_start = old_end
    let new_start = new_end
    let mut significant = false
    while i < self.changes.length() {
      let edit = self.changes[i]
      match edit {
        Equal(_) => break
        Remove(_) => old_end += 1
        Add(_) => new_end += 1
      }
      significant = significant || meaningful(edit, options)
      i += 1
    }
    if significant {
      if shown_old < old_start || shown_new < new_start {
        visit(Unchanged, {
          old_start: shown_old,
          old_end: old_start,
          new_start: shown_new,
          new_end: new_start,
        })
      }
      let kind = if old_start == old_end {
        New
      } else if new_start == new_end {
        Old
      } else {
        Changed
      }
      visit(kind, { old_start, old_end, new_start, new_end, })
      shown_old = old_end
      shown_new = new_end
    }
  }
  if shown_old < old_len || shown_new < new_len {
    visit(Unchanged, {
      old_start: shown_old,
      old_end: old_len,
      new_start: shown_new,
      new_end: new_len,
    })
  }
}
