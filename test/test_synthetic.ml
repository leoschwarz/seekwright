(* Synthetic: the keyed search endpoint whose documented request carries one field.

   The vendor documents [POST /v2/search] with a bearer token, a body of
   [query] and an answer of [results[]] with [url], [title], [text] and
   [published]. Nothing else is documented: no count parameter, no filter field,
   no price. So the promise [max_results] makes is kept by the parse, and every
   constraint the caller passed is reported as ignored — the notice is the only
   thing between a caller that asked for a domain and the belief that it got
   one.

   The wiring cases belong to the registry and config suites: an adapter never
   decides whether it is enabled. *)

module Caps = Mcp_caps
module Model = Seekwright.Model
module Provider = Seekwright.Provider
module Synthetic = Seekwright_providers.Synthetic
module A = Alcotest
module Utf8 = Seekwright_text.Utf8
open Test_support
open Adapter_support

(* The documented shape: [results[]] with [url], [title], [text] and
   [published]. The second record has no [published], as the vendor omits it
   when the source exposes none. *)
let sample =
  {|{
  "results": [
    {
      "url": "https://docs.python.org/3/whatsnew/3.14.html",
      "title": "What's New In Python 3.14",
      "text": "Python 3.14 is scheduled for release in October 2025.",
      "published": "2025-10-07T00:00:00.000Z"
    },
    {
      "url": "https://example.com/python-314",
      "title": "Python 3.14 release notes",
      "text": "The highlights of the 3.14 release."
    }
  ]
}|}

let sample_json = json_object sample

(* The row's price rule lives in the factory, so the suite injects one: the
   vendor publishes no per-call figure, so the injected price is the operator's
   own. *)
let dial ?(status = 200) ?(body = sample) ?(snippet_chars = 500) () =
  let net, sent = answered ~status ~body in
  (Synthetic.make ~cost_for:(published_price 1.50) ~snippet_chars ~key:test_key ~net (), sent)

let refusal kind ~message =
  Synthetic.make ~cost_for:(published_price 1.50) ~key:test_key ~net:(refusing kind ~message) ()

let search_of ?(status = 200) ?(body = sample) ?(snippet_chars = 500) ?(query = query ()) () =
  let provider, sent = dial ~status ~body ~snippet_chars () in
  drive provider sent query

let parse ?(snippet_chars = 500) ?(limit = 10) data = Synthetic.parse ~snippet_chars data ~limit

let record fields =
  `Assoc (("title", `String "t") :: ("url", `String "https://example.com/a") :: fields)

let results items = `Assoc [ ("results", `List items) ]

let five_results =
  `Assoc
    [
      ( "results",
        `List (List.init 5 (fun n -> record [ ("text", `String (Printf.sprintf "hit %d" n)) ])) );
    ]

let the_fixture_yields_both_records () =
  let hits = parse sample_json in
  check_int "two results" 2 (List.length hits);
  check_string "the title" "What's New In Python 3.14" (List.hd hits).result.title;
  check_string "the url" "https://docs.python.org/3/whatsnew/3.14.html" (List.hd hits).result.url;
  check_string "the second url" "https://example.com/python-314" (List.nth hits 1).result.url

let the_limit_is_honoured_in_the_parse () =
  check_int "one of two" 1 (List.length (parse ~limit:1 sample_json));
  check_int "two of five" 2 (List.length (parse ~limit:2 five_results))

let a_record_fills_snippet_and_never_text () =
  let hits = parse sample_json in
  check_opt_string "the text field is the snippet"
    (Some "Python 3.14 is scheduled for release in October 2025.") (List.hd hits).result.snippet;
  check_opt_string "text is never filled" None (List.hd hits).result.text

let the_snippet_is_capped_and_the_pre_cap_length_measured () =
  let long = "word word word word word word word word" in
  let hits = parse ~snippet_chars:20 (results [ record [ ("text", `String long) ] ]) in
  let hit = List.hd hits in
  check_opt_string "the clip keeps the head and marks the cut" (Some "word word word word…")
    hit.result.snippet;
  check_opt_int "the pre-cap length rides beside the result"
    (Some (Utf8.count long))
    hit.uncapped_chars

let the_published_date_is_kept_only_when_a_string () =
  let hits = parse sample_json in
  check_opt_string "the declared date" (Some "2025-10-07T00:00:00.000Z")
    (List.hd hits).result.published_date;
  check_opt_string "the record without one" None (List.nth hits 1).result.published_date;
  let hits = parse (results [ record [ ("published", `Int 20251007) ] ]) in
  check_opt_string "a number where a date was documented" None (List.hd hits).result.published_date

let records_without_a_url_are_dropped () =
  check_int "no url" 0
    (List.length
       (parse (`Assoc [ ("results", `List [ `Assoc [ ("title", `String "No url here") ] ]) ])))

let records_without_a_title_are_dropped () =
  check_int "no title" 0
    (List.length (parse (results [ `Assoc [ ("url", `String "https://example.com") ] ])))

let a_record_that_is_not_an_object_is_skipped () =
  check_int "the string is dropped, the object survives" 1
    (List.length (parse (results [ `String "nonsense"; record [] ])))

let missing_results_is_empty_not_an_error () =
  check_int "results is null" 0 (List.length (parse (`Assoc [ ("results", `Null) ])));
  check_int "results is absent" 0 (List.length (parse (`Assoc [])))

let non_strings =
  [
    ("a nested object", `Assoc [ ("nested", `String "object") ]);
    ("a list", `List [ `String "a"; `String "b" ]);
    ("a number", `Int 7);
  ]

let a_non_string_text_is_dropped_and_the_call_succeeds () =
  List.iter
    (fun (what, value) ->
      let body = Yojson.Safe.to_string (results [ record [ ("text", value) ] ]) in
      let outcome, _ = search_of ~body ~query:(query ~max_results:1 ()) () in
      check_int
        (Printf.sprintf "the call succeeded through %s" what)
        1 (List.length outcome.results);
      check_opt_string what None (List.hd outcome.results).result.snippet)
    non_strings

let a_string_text_still_reaches_the_model () =
  let outcome, _ = search_of ~query:(query ~max_results:1 ()) () in
  check_opt_string "the snippet" (Some "Python 3.14 is scheduled for release in October 2025.")
    (List.hd outcome.results).result.snippet

let the_url_the_adapter_builds (request : Caps.Authority.Net.request) =
  Uri.to_string request.Caps.Authority.Net.uri

let post_to_the_endpoint_with_the_bearer_key () =
  let _, request = search_of ~query:(query ~text:"python 3.14" ()) () in
  check_bool "the method" true (request.Caps.Authority.Net.meth = `POST);
  check_string "the destination"
    (Uri.to_string Synthetic.endpoint)
    (the_url_the_adapter_builds request);
  check_opt_string "the vendor's own header spelling"
    (Some ("Bearer " ^ test_key))
    (List.assoc_opt "Authorization" request.Caps.Authority.Net.headers);
  check_opt_string "the body is json" (Some "application/json")
    (List.assoc_opt "Content-Type" request.Caps.Authority.Net.headers)

let the_body_carries_the_query_and_nothing_else () =
  let _, request = search_of ~query:(query ~text:"python 3.14" ()) () in
  check_opt_string "the query goes verbatim" (Some "python 3.14") (body_field "query" request);
  let fields = Option.get (Provider.Json.members (body_of request)) in
  check_bool "one field only" true (List.length fields = 1)

let the_key_never_rides_the_url () =
  let _, request = search_of ~query:(query ~country:"de" ()) () in
  check_bool "no key in the URL" false
    (contains ~haystack:(the_url_the_adapter_builds request) ~needle:test_key)

let no_filter_field_is_ever_sent () =
  let _, request =
    search_of
      ~query:
        (query ~include_domains:[ "python.org" ] ~exclude_domains:[ "spam.example" ] ~country:"de"
           ~language:"de" ~recency:Model.Month ~safe_search:true ())
      ()
  in
  List.iter
    (fun field -> check_bool ("no " ^ field) false (has_body_field field request))
    [ "include_domains"; "exclude_domains"; "country"; "language"; "recency"; "safe_search" ]

let no_result_count_is_ever_sent () =
  (* The endpoint documents no count parameter, so the request is the same at two
     results and at twenty and only the parse differs. *)
  let _, narrow = search_of ~query:(query ~max_results:2 ()) () in
  let _, wide = search_of ~query:(query ~max_results:20 ()) () in
  check_string "the request does not move with max_results"
    (Yojson.Safe.to_string (body_of narrow))
    (Yojson.Safe.to_string (body_of wide));
  check_bool "no max_results field" false (has_body_field "max_results" wide);
  check_bool "no limit field" false (has_body_field "limit" wide)

let every_constraint_is_reported_as_ignored () =
  let outcome, _ =
    search_of
      ~query:
        (query ~include_domains:[ "python.org" ] ~country:"de" ~recency:Model.Month
           ~safe_search:true ())
      ()
  in
  let notice = Option.get outcome.notice in
  List.iter
    (fun needle ->
      check_bool ("the notice names " ^ needle) true (contains ~haystack:notice ~needle))
    [ "domain"; "dates"; "country/language"; "safe-search" ]

let an_unconstrained_query_carries_no_notice () =
  let outcome, _ = search_of () in
  check_opt_string "nothing dropped" None outcome.notice

let the_payment_status_and_the_rate_limit_are_quota () =
  List.iter
    (fun status ->
      let provider, _ = dial ~status ~body:sample () in
      match Provider.search provider (query ()) with
      | Ok _ -> A.failf "HTTP %d was accepted" status
      | Error failure ->
          check_string "the sentence names the quota"
            "rate limited or the hourly search quota is exhausted" failure.message;
          check_bool "the quota kind" true (failure.kind = Provider.Quota);
          check_bool "a spent quota is not transient" false failure.retryable)
    [ 402; 429 ]

let a_body_that_quotes_the_key_is_not_echoed () =
  let body = Printf.sprintf "{\"error\":\"upstream echoed %s\"}" test_key in
  let provider, _ = dial ~status:402 ~body () in
  match Provider.search provider (query ()) with
  | Ok _ -> A.failf "HTTP 402 was accepted"
  | Error failure ->
      check_bool "the vendor's page is not quoted" false
        (contains ~haystack:(Provider.render_error failure) ~needle:test_key)

let a_network_failure_does_not_echo_the_request () =
  let provider = refusal Caps.Error.Denied ~message:"connection refused to Bearer: test-key" in
  match Provider.search provider (query ()) with
  | Ok _ -> A.failf "a refused grant was accepted"
  | Error failure ->
      check_string "the network row" "network error" failure.message;
      check_bool "nothing about the request rides along" false
        (contains ~haystack:(Provider.render_error failure) ~needle:test_key)

let the_result_carries_the_injected_price () =
  let outcome, _ = search_of ~query:(query ~max_results:20 ()) () in
  check_string "named by the adapter that served it" "synthetic" outcome.provider;
  check_opt_number "the operator's own rate" (Some 0.0015) outcome.cost_usd

let the_adapter_dials_the_endpoint_it_declares () =
  check_string "the endpoint" "https://api.synthetic.new/v2/search"
    (Uri.to_string Synthetic.endpoint);
  let _, request = search_of () in
  check_bool "and the adapter dials that host" true
    (Uri.host request.Caps.Authority.Net.uri = Uri.host Synthetic.endpoint)

let () =
  A.(
    run "seekwright/synthetic"
      [
        ( "parsing",
          [
            test_case "the documented fixture yields both records" `Quick
              the_fixture_yields_both_records;
            test_case "the limit is honoured in the parse" `Quick the_limit_is_honoured_in_the_parse;
            test_case "a record fills snippet and never text" `Quick
              a_record_fills_snippet_and_never_text;
            test_case "the snippet is capped and the pre-cap length measured" `Quick
              the_snippet_is_capped_and_the_pre_cap_length_measured;
            test_case "the published date is kept only when a string" `Quick
              the_published_date_is_kept_only_when_a_string;
            test_case "records without a url are dropped" `Quick records_without_a_url_are_dropped;
            test_case "records without a title are dropped" `Quick
              records_without_a_title_are_dropped;
            test_case "a record that is not an object is skipped" `Quick
              a_record_that_is_not_an_object_is_skipped;
            test_case "missing results is empty, not an error" `Quick
              missing_results_is_empty_not_an_error;
          ] );
        ( "the upstream field guards",
          [
            test_case "a non-string text is dropped and the call succeeds" `Quick
              a_non_string_text_is_dropped_and_the_call_succeeds;
            test_case "a string text still reaches the model" `Quick
              a_string_text_still_reaches_the_model;
          ] );
        ( "the request",
          [
            test_case "POST to the endpoint, key in the Authorization header" `Quick
              post_to_the_endpoint_with_the_bearer_key;
            test_case "the body carries the query and nothing else" `Quick
              the_body_carries_the_query_and_nothing_else;
            test_case "the key never rides the URL" `Quick the_key_never_rides_the_url;
            test_case "no filter field is ever sent" `Quick no_filter_field_is_ever_sent;
            test_case "no result count is ever sent" `Quick no_result_count_is_ever_sent;
          ] );
        ( "the constraint report",
          [
            test_case "every constraint is reported as ignored" `Quick
              every_constraint_is_reported_as_ignored;
            test_case "an unconstrained query carries no notice" `Quick
              an_unconstrained_query_carries_no_notice;
          ] );
        ( "the failures this adapter owns",
          [
            test_case "the payment status and the rate limit are quota" `Quick
              the_payment_status_and_the_rate_limit_are_quota;
            test_case "the body behind the payment status is not echoed" `Quick
              a_body_that_quotes_the_key_is_not_echoed;
            test_case "a network failure does not echo the request" `Quick
              a_network_failure_does_not_echo_the_request;
          ] );
        ( "cost and endpoint",
          [
            test_case "the result carries the injected price" `Quick
              the_result_carries_the_injected_price;
            test_case "the adapter dials the endpoint it declares" `Quick
              the_adapter_dials_the_endpoint_it_declares;
          ] );
      ])
