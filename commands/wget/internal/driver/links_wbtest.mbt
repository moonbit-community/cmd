///|
test "recursive scheduling keeps first discovery order and resolves a changed base once" {
  let root = "https://example.test/start"
  let urls = [root, root]
  let queue = DownloadQueue::new(urls, recursive=true)
  let policy = parse_options(["-r", root]).links.unwrap()
  queue.add_links(
    "<a href='/start'>home</a><base href='/docs/'><a href='a'>a</a><a href='b'>b</a><a href='a#top'>a</a>",
    root,
    policy,
    root~,
    depth=0,
    same_origin_only=false,
  )
  let first = "https://example.test/docs/a"
  queue.add_links(
    "<a href='b'>b</a><a href='c'>c</a>",
    first,
    policy,
    root~,
    depth=1,
    same_origin_only=false,
  )
  assert_eq(queue.items, [
    (root, root, 0),
    (first, root, 1),
    ("https://example.test/docs/b", root, 1),
    ("https://example.test/docs/c", root, 2),
  ])
  assert_eq(DownloadQueue::new(urls, recursive=false).items.length(), 2)
}
