///|
fn workspace_network_executor(root : String) -> @network.Executor {
  {
    invoke: invocation => {
      let program = @harness.command_program()
      let args = @harness.command_args(
        root,
        invocation.command,
        invocation.args,
      )
      {
        run: @harness.run_with_deadline(
          program,
          args,
          15000,
          stdin=invocation.stdin,
          cwd=invocation.cwd,
          extra_env=invocation.environment,
        ),
        source_version: if @harness.published_mode() {
          args[0]
        } else {
          @harness.wasm_path(root, invocation.command)
        },
        program,
        args,
        infrastructure_error: None,
        retain_identity: true,
      }
    },
  }
}
