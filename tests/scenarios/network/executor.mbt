///|
pub(all) struct Invocation {
  command : String
  args : Array[String]
  stdin : Bytes
  cwd : String
  environment : Map[String, String]
}

///|
pub(all) struct Execution {
  run : @harness.TimedRun
  source_version : String
  program : String
  args : Array[String]
  infrastructure_error : String?
  retain_identity : Bool
}

///|
pub(all) struct Executor {
  invoke : async (Invocation) -> Execution
}

///|
/// Both launch adapters execute these same assertions and retain their raw
/// effects. The caller supplies the artifact identity and oracle preflight.
pub async fn run(
  id : String,
  executor : Executor,
  work : String,
  oracle_image? : String,
) -> Unit {
  match id {
    "network-curl-http-cookie" =>
      network_http_cookie_scenario(
        executor,
        work,
        command="curl",
        oracle_image?,
      )
    "network-wget-http-cookie" =>
      network_http_cookie_scenario(
        executor,
        work,
        command="wget",
        oracle_image?,
      )
    "network-curl-cookie-lifecycle" =>
      network_curl_transfers_scenario(
        executor,
        work,
        corpus="curl-cookie-lifecycle",
        oracle_image?,
      )
    "network-curl-http-retry" =>
      network_curl_transfers_scenario(
        executor,
        work,
        corpus="curl-http-retry",
        oracle_image?,
      )
    "network-curl-cookie-domains" =>
      network_cookie_domains_scenario(
        executor,
        work,
        tool="curl",
        oracle_image?,
      )
    "network-wget-cookie-domains" =>
      network_cookie_domains_scenario(
        executor,
        work,
        tool="wget",
        oracle_image?,
      )
    "network-auth-cookie" => network_cli_scenario(executor, work, oracle_image?)
    "network-transfer-boundaries" =>
      network_transfer_scenario(executor, work, oracle_image?)
    "network-cookie-suffix" => {
      let failures : Array[String] = []
      network_cookie_suffix_scenario(executor, work, failures, oracle_image?)
      guard failures.is_empty() else { fail(failures.join("\n")) }
    }
    "network-idna" => network_idna_scenario(executor, work, oracle_image?)
    "network-wget-cookies" =>
      network_wget_cookies_scenario(executor, work, oracle_image?)
    "network-wget-cookie-expiry" =>
      network_wget_cookies_scenario(
        executor,
        work,
        oracle_image?,
        corpus="wget-cookie-expiry",
      )
    "network-wget-cookie-dates" =>
      network_wget_cookies_scenario(
        executor,
        work,
        oracle_image?,
        corpus="wget-cookie-dates",
      )
    "network-wget-authentication" =>
      network_wget_authentication_scenario(executor, work, oracle_image?)
    "network-wget-authentication-session" =>
      network_wget_authentication_scenario(executor, work, labels=[
        "options-other-host-not-cached",
      ])
    "network-wget-authentication-replay" =>
      network_wget_authentication_scenario(executor, work, labels=[
        "extra-option-body-file-replay",
      ])
    "network-wget-authentication-rejection" =>
      network_wget_authentication_scenario(executor, work, labels=[
        "url-rejection",
      ])
    "network-wget-authentication-option-error" =>
      network_wget_authentication_scenario(executor, work, labels=[
        "extra-boolean-rejection-invalid",
      ])
    _ =>
      raise @harness.ScenarioInfrastructure(
        "unknown shared network scenario: " + id,
      )
  }
}
