///|
pub(all) struct TreeOptions {
  column : String
  id : String
  parent : String
}

///|
priv struct TreeColumns {
  id : Int32
  parent : Int32
}

///|
priv struct TreeCellWidths {
  column : DisplayColumn
  rows : Array[Int32]
}

///|
pub fn Table::has_tree(self : Table) -> Bool {
  self.tree is Some(_) || self.columns.iter().any(column => column.tree)
}

///|
pub struct TreeBuilder {
  priv keys : TreeColumns
  priv ids : Array[Bytes?]
  priv children_by_id : Map[Bytes, Array[Int32]]
  priv cell_widths : Array[TreeCellWidths]
}

///|
pub fn Table::tree_builder(self : Table, text~ : Bool) -> TreeBuilder? {
  self.tree.map(keys => {
    keys,
    ids: [],
    children_by_id: Map([]),
    cell_widths: if text {
      self.columns
      .filter(column => column.tree)
      .map(column => { column, rows: [], })
    } else {
      []
    },
  })
}

///|
pub fn TreeBuilder::add(self : TreeBuilder, fields : Array[Field]) -> Unit {
  let index = self.ids.length()
  self.ids.push(fields.get(self.keys.id).map(f => f.data.to_owned()))
  if fields.get(self.keys.parent) is Some(parent) {
    self.children_by_id
    .get_or_init(parent.data.to_owned(), () => [])
    .push(index)
  }
  for cell in self.cell_widths {
    cell.rows.push(
      fields.get(cell.column.source).map(f => f.width).unwrap_or(0),
    )
  }
}

///|
pub struct RowTree {
  priv first_child : FixedArray[Int32]
  priv next_sibling : FixedArray[Int32]
}

///|
pub fn TreeBuilder::finish(self : TreeBuilder) -> RowTree {
  let n = self.ids.length()
  let parents = FixedArray::make(n, -1)
  let counts = FixedArray::make(n, 0)
  for parent, key in self.ids {
    guard key is Some(key) && self.children_by_id.get(key) is Some(children) else {
      continue
    }
    for child in children {
      if child == parent {
        continue
      }
      // A leaf cannot be an ancestor. Check existing links before reparenting a subtree.
      if counts[child] > 0 {
        let mut ancestor = parents[parent]
        while ancestor >= 0 && ancestor != child {
          ancestor = parents[ancestor]
        }
        if ancestor == child {
          continue
        }
      }
      if parents[child] >= 0 {
        counts[parents[child]] -= 1
      }
      parents[child] = parent
      counts[parent] += 1
    }
  }
  // Slot n is the parent of all roots, preserving their input order.
  let first_child = FixedArray::make(n + 1, -1)
  let next_sibling = FixedArray::make(n, -1)
  for i = n - 1; i >= 0; i = i - 1 {
    let parent = if parents[i] < 0 { n } else { parents[i] }
    next_sibling[i] = first_child[parent]
    first_child[parent] = i
  }
  let tree : RowTree = { first_child, next_sibling, }
  if !self.cell_widths.is_empty() {
    let walk = tree.walk()
    while walk.next() is Some(i) {
      let art = walk.depth() * 2
      for cell in self.cell_widths {
        let measured = cell.rows[i] + art
        if measured > cell.column.width {
          cell.column.width = sized_width(
            measured,
            cell.column.minimum,
            cell.column.hint,
            cell.column.strict,
          )
        }
      }
    }
  }
  tree
}

///|
pub struct TreeWalk {
  priv tree : RowTree
  priv ancestors : Array[Int32]
  priv mut current : Int32
}

///|
pub fn RowTree::walk(self : RowTree) -> TreeWalk {
  { tree: self, ancestors: [], current: self.next_sibling.length(), }
}

///|
pub fn TreeWalk::next(self : TreeWalk) -> Int32? {
  if self.current < 0 {
    return None
  }
  let root = self.tree.next_sibling.length()
  let first = self.tree.first_child[self.current]
  if first >= 0 {
    if self.current != root {
      self.ancestors.push(self.current)
    }
    self.current = first
  } else {
    let mut sibling = if self.current == root {
      -1
    } else {
      self.tree.next_sibling[self.current]
    }
    while sibling < 0 {
      guard self.ancestors.pop() is Some(parent) else { break }
      sibling = self.tree.next_sibling[parent]
    }
    self.current = sibling
  }
  if self.current < 0 {
    None
  } else {
    Some(self.current)
  }
}

///|
pub fn TreeWalk::depth(self : TreeWalk) -> Int32 {
  self.ancestors.length()
}

///|
pub fn TreeWalk::has_children(self : TreeWalk) -> Bool {
  self.tree.first_child[self.current] >= 0
}

///|
fn TreeWalk::art(
  self : TreeWalk,
  profile : @textwidth.Profile,
  guides~ : Bool,
) -> Field {
  let depth = self.depth()
  let (vertical, branch, last) = if profile == Utf8 {
    ("│ ", "├─", "└─")
  } else {
    ("| ", "|-", "`-")
  }
  let prefix = StringBuilder()
  for level in 1..<depth {
    let ancestor = self.ancestors[level]
    prefix.write_string(
      if self.tree.next_sibling[ancestor] >= 0 {
        vertical
      } else {
        "  "
      },
    )
  }
  if depth > 0 {
    let sibling = self.tree.next_sibling[self.current] >= 0
    prefix.write_string(
      if guides {
        if sibling {
          vertical
        } else {
          "  "
        }
      } else if sibling {
        branch
      } else {
        last
      },
    )
  }
  let extra = guides && self.has_children()
  if extra {
    prefix.write_string(vertical)
  }
  {
    data: @utf8.encode(prefix.to_string())[:],
    width: 2 * (depth + (if extra { 1 } else { 0 })),
  }
}
