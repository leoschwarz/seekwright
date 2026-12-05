(* The HTTP listener's optional shared token: the comparison, the header shape,
   the enabled/disabled decision, and the one environment variable it reads. *)

module Auth = Seekwright.Auth
module Config = Seekwright.Config
module A = Alcotest

let test_constant_time_equal () =
  A.(check bool) "equal strings match" true (Auth.constant_time_equal "token" "token");
  A.(check bool) "a different value does not" false (Auth.constant_time_equal "token" "tokeN");
  A.(check bool) "a prefix is not a match" false (Auth.constant_time_equal "token" "token-and-more");
  A.(check bool)
    "a longer value is not a match" false
    (Auth.constant_time_equal "token-and-more" "token");
  A.(check bool) "two empty values match" true (Auth.constant_time_equal "" "")

let test_bearer_token () =
  A.(check (option string))
    "the bearer scheme is accepted" (Some "secret")
    (Auth.bearer_token "Bearer secret");
  A.(check (option string))
    "the scheme is case-insensitive" (Some "secret")
    (Auth.bearer_token "bEaReR secret");
  A.(check (option string)) "another scheme is not" None (Auth.bearer_token "Basic secret");
  A.(check (option string)) "a bare word is not" None (Auth.bearer_token "secret");
  A.(check (option string)) "the scheme alone is not" None (Auth.bearer_token "Bearer");
  A.(check (option string)) "a missing separator is not" None (Auth.bearer_token "Bearersecret")

let test_authorized () =
  A.(check bool)
    "no configured key disables authentication" true
    (Auth.authorized ~api_key:None ~authorization:None);
  A.(check bool)
    "and ignores a stray header" true
    (Auth.authorized ~api_key:None ~authorization:(Some "Bearer anything"));
  A.(check bool)
    "a configured key requires a header" false
    (Auth.authorized ~api_key:(Some "secret") ~authorization:None);
  A.(check bool)
    "a malformed header is refused" false
    (Auth.authorized ~api_key:(Some "secret") ~authorization:(Some "secret"));
  A.(check bool)
    "a wrong token is refused" false
    (Auth.authorized ~api_key:(Some "secret") ~authorization:(Some "Bearer another"));
  A.(check bool)
    "the configured token is accepted" true
    (Auth.authorized ~api_key:(Some "secret") ~authorization:(Some "Bearer secret"))

let test_server_api_key_reads_the_environment () =
  Unix.putenv "SEEKWRIGHT_API_KEY" "from-env";
  A.(check (option string)) "the variable is read" (Some "from-env") (Config.server_api_key ());
  Unix.putenv "SEEKWRIGHT_API_KEY" "";
  A.(check (option string)) "an empty value is unset" None (Config.server_api_key ())

let () =
  A.run "auth"
    [
      ( "credentials",
        [
          A.test_case "constant-time equality" `Quick test_constant_time_equal;
          A.test_case "the bearer shape" `Quick test_bearer_token;
          A.test_case "the enabled/disabled decision" `Quick test_authorized;
          A.test_case "the environment variable" `Quick test_server_api_key_reads_the_environment;
        ] );
    ]
