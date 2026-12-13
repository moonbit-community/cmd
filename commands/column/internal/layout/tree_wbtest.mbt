///|
test "forward references in a deep hidden tree retain every record in depth-first order" {
  let table = Table::new(
    [5, 5, 4],
    {
      ..TableOptions::new(),
      hide: Some(ColumnSelection::parse("3")),
      tree: Some({ column: "3", id: "1", parent: "2", }),
    },
    profile=CBytes,
  )
  let builder = table.tree_builder(text=true).unwrap()
  let separator = Separator::new(None)
  let n = 8000
  for id = n - 1; id >= 0; id = id - 1 {
    let record = @utf8.encode("\{id} \{id - 1} name")
    builder.add(separator.table_fields(record[:]))
  }
  let walk = builder.finish().walk()
  for depth in 0..<n {
    assert_eq(walk.next(), Some(n - depth - 1))
    assert_eq(walk.depth(), depth)
    assert_eq(walk.has_children(), depth < n - 1)
  }
  assert_eq(walk.next(), None)
  assert_eq(walk.next(), None)
}
