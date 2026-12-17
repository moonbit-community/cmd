///|
test "command launchers preserve arguments and exact child coordinates" {
  defer configure_commands(Map([]), "moonrun")
  configure_commands(Map([]), "/runtime/moonrun")
  assert_eq(command_program(), "/runtime/moonrun")
  assert_eq(command_args("/artifacts", "echo", ["--", "a b", "中文"]), [
    wasm_path("/artifacts", "echo"),
    "--",
    "--",
    "a b",
    "中文",
  ])
  configure_commands(
    { "find": "cli/find@0.2.3", "printf": "cli/printf@0.1.3" },
    "/runtime/moonx",
  )
  assert_eq(command_line("unused", "printf", ["%s", "a b"]), [
    "/runtime/moonx", "cli/printf@0.1.3", "--", "%s", "a b",
  ])
  assert_eq(command_args("unused", "find", ["."], policy="/policy.json"), [
    "--experimental-policy", "/policy.json", "cli/find@0.2.3", "--", ".",
  ])
  assert_eq(command_args("unused", "printf", ["--", "-r"]), [
    "cli/printf@0.1.3", "--", "--", "-r",
  ])
  assert_eq(command_version("find"), Some("0.2.3"))
  assert_false(command_available("timeout"))
  try command_args("/artifacts", "timeout", []) catch {
    _ => ()
  } noraise {
    _ => fail("missing coordinate fell back to workspace")
  }
}

///|
test "module coordinates reject missing duplicate mismatched and mutable declarations" {
  for
    source in [
      "", "name = \"cli/cat\"", "name = \"other/cat\"\nversion = \"0.2.2\"", "name = \"cli/cat\"\nversion = \"0.2.2\"\nversion = \"0.2.3\"",
      "name = \"cli/cat\"\nname=\"cli/cat\"\nversion = \"1.2.3\"", "name = \"cli/cat\"\nversion = \"1.2.3\"\nversion=\"1.2.4\"",
    ] {
    try parse_module_version("cat", source) catch {
      _ => ()
    } noraise {
      _ => fail("invalid module accepted")
    }
  }
  for
    version in [
      "latest", "", "0.2", "0.2.2 --help", "0.2.2@latest", "../0.2.2", "1.*.3", "01.2.3",
      "1.2.3.4", "1.2.3-", "1.2.3-01", "1.2.3+", "1.2.3+a+b",
    ] {
    try
      parse_module_version(
        "cat",
        "name = \"cli/cat\"\nversion = " + Json(version).stringify(),
      )
    catch {
      _ => ()
    } noraise {
      _ => fail("mutable module version accepted")
    }
  }
  for version in ["0.2.2", "1.2.3-rc.1", "1.2.3-rc-1+build.01"] {
    assert_eq(
      parse_module_version(
        "cat",
        "name=\"cli/cat\"\nversion = " +
        Json(version).stringify() +
        " // pinned\n",
      ),
      version,
    )
  }
}
