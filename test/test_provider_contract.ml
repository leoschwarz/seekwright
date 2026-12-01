(* The failure rows every HTTP adapter owes, driven over every adapter module
   on disk.

   The guarantee in the Python suite's provider-contract cases: the six rows
   provider-contract.md's Failures table fixes are one promise, and an adapter
   that skips one skips it silently — which is why the table is driven over
   every adapter rather than trusting each adapter's own file to have copied it.

   That suite reads the table out of the document so code and contract cannot
   drift in either direction. This one names the rows instead, because the
   table's {i signals} are spelled in httpx vocabulary while the port's are the
   two kinds a {!Seekwright.Provider.Net.t} grant answers with: the row that has
   to stay shared is the {i answer}, not the exception name that triggers it.

   Driven: authentication, any other [>= 400], the operation bound, a transport
   failure, a body that does not decode, and a body that decodes to something
   that is not an object. Deliberately not: the quota row, which is driven for
   its kind alone — {i which} statuses a backend reads as "you have run out" and
   what that failure is called are per-vendor facts, pinned in each adapter's
   own suite, exactly as the Python suite leaves that split.

   The MCP-backed half of this inventory ([exa], [exa:free], and the free half
   of [parallel:free]) has no REST status line to map: its status mapping
   belongs to the shared {!Seekwright_providers.Mcp_client}, pinned by its own
   suite, so the adapter set driven here is every adapter module on disk except
   that client and [exa]. [parallel] is driven for its REST half, which is what
   the [parallel] row builds. *)

module Caps = Mcp_caps
module Model = Seekwright.Model
module Provider = Seekwright.Provider
module A = Alcotest
open Test_support

(* Never sent to anything real: it is the string a leak would carry. *)
let probe_key = "contract-probe-key-4c1f"

let probe_query =
  {
    Model.query = "wal";
    max_results = 3;
    include_domains = [];
    exclude_domains = [];
    country = None;
    language = None;
    recency = None;
    safe_search = None;
  }

let clock () = 1_700_000_000.

(* One adapter: its name, how to build it behind a given Net, and the places
   the shared table lets a backend speak for itself. [auth_message] overrides the
   auth row's wording where an adapter names what the operator has to fix;
   [quota_statuses] narrows the statuses this backend reads as "you have run out"
   — a self-hosted instance bills nobody, so a payment status is not its answer;
   [non_object_is_empty] marks the backend whose shared parser answers a
   non-object document with an empty result set — an honest "this is not a
   result set", pinned in that adapter's own suite — instead of calling it a
   malformed response. *)
type adapter = {
  name : string;
  build : Provider.Net.t -> Provider.t;
  auth_message : string option;
  quota_statuses : int list;
  non_object_is_empty : bool;
}

let shared_quota_statuses = [ 402; 429 ]

(* The row owns the price, so the contract hands every adapter a zero one: what this suite drives is
   the shared behaviour behind {!Seekwright.Provider.http_search}, never a figure. *)
let no_price = fun _max_results -> 0.0

let adapters =
  [
    {
      name = "algolia";
      build =
        (fun net ->
          Seekwright_providers.Algolia.make ~cost_for:no_price ~app_id:"app123"
            ~endpoint:
              (Seekwright_providers.Algolia.endpoint_of_deployment ~app_id:"app123"
                 ~index:"products")
            ~key:probe_key ~net ());
      auth_message = None;
      (* 402 is Algolia's [FeatureNotEnabled] — a plan question like the 429 rate
         limit — so the widened house row is this name's own. *)
      quota_statuses = shared_quota_statuses;
      non_object_is_empty = false;
    };
    {
      name = "anysearch";
      build = (fun net -> Seekwright_providers.Anysearch.make ~cost_for:no_price ~net ());
      auth_message = None;
      quota_statuses = shared_quota_statuses;
      non_object_is_empty = false;
    };
    {
      name = "deepseek";
      build =
        (fun net ->
          Seekwright_providers.Deepseek.make ~cost_for:no_price ~net ~key:probe_key ~now:clock ());
      auth_message = None;
      (* 402 is DeepSeek's own "insufficient balance" answer, so the payment
         status belongs to the quota row here. Its 408 row is narrower than the
         table's [>= 400] row — documented as the request-body read timing out,
         retryable like the table says, with a wording of its own — and is pinned
         in the adapter's own suite. *)
      quota_statuses = shared_quota_statuses;
      non_object_is_empty = false;
    };
    {
      name = "freeserp";
      build = (fun net -> Seekwright_providers.Freeserp.make ~cost_for:no_price ~now:clock ~net ());
      auth_message = None;
      quota_statuses = shared_quota_statuses;
      non_object_is_empty = false;
    };
    {
      name = "linkup";
      build =
        (fun net ->
          Seekwright_providers.Linkup.make ~cost_for:no_price ~net ~key:probe_key ~now:clock ());
      auth_message = None;
      (* Linkup's 402 belongs to the keyless x402 lane this adapter never enters,
         so a payment status on a bearer-keyed request is the [HTTP 402] row. *)
      quota_statuses = [ 429 ];
      non_object_is_empty = false;
    };
    {
      name = "querit";
      build =
        (fun net -> Seekwright_providers.Querit.make ~cost_for:no_price ~net ~key:probe_key ());
      auth_message = None;
      (* 429 is the documented 1 QPS free limit and the exhausted monthly
         allowance answers the same code; 402 says the same about the account. *)
      quota_statuses = shared_quota_statuses;
      non_object_is_empty = false;
    };
    {
      name = "scrappa";
      build =
        (fun net -> Seekwright_providers.Scrappa.make ~cost_for:no_price ~net ~key:probe_key ());
      auth_message = None;
      quota_statuses = shared_quota_statuses;
      non_object_is_empty = false;
    };
    {
      name = "search1api";
      build =
        (fun net -> Seekwright_providers.Search1api.make ~cost_for:no_price ~net ~key:probe_key ());
      auth_message = None;
      (* 402 is documented ([application/problem+json]) for a bearer-keyed
         client: the credits are gone, the same failure as the rate limit. *)
      quota_statuses = shared_quota_statuses;
      non_object_is_empty = false;
    };
    {
      name = "parallel";
      build =
        (fun net ->
          Seekwright_providers.Parallel.make ~cost_for:no_price ~net ~key:probe_key ~now:clock ());
      auth_message = None;
      (* 402 and 429 are one sentence for this backend — "rate limited or out
         of credits" — because the payment status and the rate limit are the
         same account fact at this endpoint. And its parser reads [results]
         through the shared [parse_results], which answers a non-object
         document with an empty result set — "a JSON array or scalar is not a
         result set" — rather than calling it malformed; that honesty is
         pinned in [test_parallel.ml], so the non-object row is not driven
         here. *)
      quota_statuses = shared_quota_statuses;
      non_object_is_empty = true;
    };
    {
      name = "searxng";
      build =
        (fun net ->
          Seekwright_providers.Searxng.make ~cost_for:no_price ~net
            ~endpoint:(Uri.of_string "http://searx.invalid/search")
            ());
      (* A locked-down instance can refuse the JSON format specifically, so this
         adapter names what to fix. *)
      auth_message = Some "authentication rejected (enable `format=json` for this client)";
      quota_statuses = [ 429 ];
      non_object_is_empty = false;
    };
    {
      name = "serpapi";
      build =
        (fun net -> Seekwright_providers.Serpapi.make ~cost_for:no_price ~net ~key:probe_key ());
      auth_message = None;
      (* 429 is documented as the hourly throughput limit, or an exhausted
         account; 402 for this vendor says the same about the account. The key
         rides the query string, so the leak probe matters doubly here: the
         grant's refusal message carries [probe_key], and the URL it was built
         from carries the real credential. *)
      quota_statuses = shared_quota_statuses;
      non_object_is_empty = false;
    };
    {
      name = "serper";
      build =
        (fun net -> Seekwright_providers.Serper.make ~cost_for:no_price ~net ~key:probe_key ());
      auth_message = None;
      quota_statuses = shared_quota_statuses;
      non_object_is_empty = false;
    };
    {
      name = "synthetic";
      build =
        (fun net -> Seekwright_providers.Synthetic.make ~cost_for:no_price ~key:probe_key ~net ());
      auth_message = None;
      (* 402 is the vendor's payment-required row and 429 its hourly search
         quota, so both ride the quota row. *)
      quota_statuses = shared_quota_statuses;
      non_object_is_empty = false;
    };
    {
      name = "tavily";
      build =
        (fun net -> Seekwright_providers.Tavily.make ~cost_for:no_price ~net ~key:probe_key ());
      auth_message = None;
      (* Tavily's quota pair is 429 and its own 432 (monthly credits exhausted);
         402 is not a status this vendor answers with, so it stays on the plain
         [HTTP 402] row rather than being read as a spent quota. *)
      quota_statuses = [ 429; 432 ];
      non_object_is_empty = false;
    };
    {
      name = "tinyfish";
      build =
        (fun net -> Seekwright_providers.Tinyfish.make ~cost_for:no_price ~net ~key:probe_key ());
      auth_message = None;
      (* 402 here reads "Search API access is required for your account", which is
         the account question the quota row is for — the same status is the plain
         HTTP row for [linkup], which prices it as x402 instead. *)
      quota_statuses = shared_quota_statuses;
      non_object_is_empty = false;
    };
  ]

(* Each row says how to answer the adapter's grant: a status line, a body, or a
   transport failure whose own message carries [probe_key] on purpose — the
   contract is that none of it reaches the failure the engine logs. *)

type probe = {
  label : string;
  status : int;
  body : string;
  refusal : (unit, Caps.Error.t) result;
      (** [Ok ()] answers with [status] and [body]; [Error e] refuses the request instead, which is
          how the timeout and network rows are cast. *)
}

let responding label ?(status = 200) ?(body = "{}") () = { label; status; body; refusal = Ok () }

let refusing label kind =
  {
    label;
    status = 0;
    body = "";
    refusal =
      Error (Caps.Error.make kind ~message:(Printf.sprintf "dial failed, x-api-key: %s" probe_key));
  }

(* The rows, in the table's order, with the answer each one owes. [message] is
   [None] where the contract leaves the wording to the adapter — the quota row,
   which is pinned for its kind only. *)
type row = {
  key : string;
  expected_kind : Provider.error_kind;
  message : int -> string option;
      (** [None] for the rows whose wording is the adapter's own; otherwise a function of the
          status, because the [>= 400] row names the code. *)
  retryable : bool;
  probes : probe list;
}

let other_statuses = [ 400; 418; 500 ]

let non_object_bodies =
  [
    ("empty-array", "[]");
    ("array-of-records", {|[{"title": "t", "url": "https://x"}]|});
    ("null", "null");
    ("number", "42");
    ("bare-string", "\"a bare string\"");
  ]

let rows =
  [
    {
      key = "auth";
      expected_kind = Provider.Failure;
      message = (fun _status -> Some "authentication rejected (check API key)");
      retryable = false;
      probes = [ responding "status 401" ~status:401 (); responding "status 403" ~status:403 () ];
    };
    {
      key = "http";
      expected_kind = Provider.Failure;
      message = (fun code -> Some (Printf.sprintf "HTTP %d" code));
      retryable = true;
      probes =
        List.map
          (fun code -> responding (Printf.sprintf "status %d" code) ~status:code ())
          other_statuses;
    };
    {
      key = "quota-kind-only";
      expected_kind = Provider.Quota;
      (* The table writes this row's message as [...]: which statuses mean "out
         of credits", and what that failure is called, are the per-adapter
         quirks each adapter's own suite pins. So the statuses driven here come
         from the adapter's [quota_statuses], not from the row. *)
      message = (fun _status -> None);
      retryable = false;
      probes = [];
    };
    {
      key = "timeout";
      expected_kind = Provider.Failure;
      message = (fun _status -> Some "request timed out");
      retryable = true;
      probes = [ refusing "the grant's operation bound" Caps.Error.Timeout ];
    };
    {
      key = "network";
      expected_kind = Provider.Failure;
      message = (fun _status -> Some "network error");
      retryable = true;
      probes =
        [
          refusing "the endpoint refused the grant" Caps.Error.Denied;
          refusing "the request was invalid" Caps.Error.Invalid;
          refusing "the name did not resolve" Caps.Error.Unavailable;
          refusing "it reached the peer and still failed" Caps.Error.Failed;
        ];
    };
    {
      key = "malformed-json";
      expected_kind = Provider.Failure;
      message = (fun _status -> Some "malformed JSON response");
      retryable = true;
      probes =
        [
          responding "an html body" ~body:{|<html>not json at all</html>|} ();
          responding "an html body quoting the key"
            ~body:(Printf.sprintf "<html>upstream echoed %s</html>" probe_key)
            ();
          responding "an empty body" ~body:"" ();
        ];
    };
    {
      key = "non-object";
      expected_kind = Provider.Failure;
      message = (fun _status -> Some "malformed JSON response");
      retryable = true;
      probes = List.map (fun (label, body) -> responding label ~body ()) non_object_bodies;
    };
  ]

let net_of probe =
  {
    Provider.Net.request =
      (fun _ ->
        match probe.refusal with
        | Error failure -> Error failure
        | Ok () -> Ok { Caps.Authority.Net.status = probe.status; headers = []; body = probe.body });
  }

let where adapter row probe = Printf.sprintf "%s [%s: %s]" adapter.name row.key probe.label

(* Every way one adapter departs from one row. The two rows with a per-adapter
   reading — auth's wording and quota's statuses — are resolved through the
   adapter, so a deviation is a field on its record rather than a row dropped
   from the table. *)
let probes_for adapter row =
  match row.key with
  | "quota-kind-only" ->
      List.map
        (fun code -> responding (Printf.sprintf "status %d" code) ~status:code ())
        adapter.quota_statuses
  (* A backend whose parser answers a non-object document with an empty
     result set is not departing from the row — it holds a different, pinned
     sentence for that body, so the row's probes are simply not its contract. *)
  | "non-object" when adapter.non_object_is_empty -> []
  | _ -> row.probes

let expected_message adapter row status =
  match (row.key, adapter.auth_message) with
  | "auth", Some wording -> Some wording
  | _ -> row.message status

(* Every way one adapter departs from one row. *)
let problems adapter row probe =
  let provider = adapter.build (net_of probe) in
  match Provider.search provider probe_query with
  | Ok outcome ->
      [
        Printf.sprintf "%s: returned %d results instead of failing" (where adapter row probe)
          (List.length outcome.results);
      ]
  | Error error ->
      (* The record's [provider] field shares its name with [outcome]'s, so the
         annotation is what picks the failure's. *)
      let (failure : Provider.error) = error in
      let here = where adapter row probe in
      let kind =
        let shown k = match k with Provider.Quota -> "quota" | Provider.Failure -> "failure" in
        if failure.kind = row.expected_kind then []
        else
          [
            Printf.sprintf "%s: answered %s, the table says %s" here (shown failure.kind)
              (shown row.expected_kind);
          ]
      in
      (* The [error_kind] is the load-bearing half of the row: it is what the
         engine branches on, so a quota failure reported as an ordinary one (or
         the reverse) benches the name in the health board or sends the fallback
         walk the wrong way, whatever the message says. *)
      let wording =
        match expected_message adapter row probe.status with
        | None -> []
        | Some expected when expected = failure.message -> []
        | Some expected ->
            [ Printf.sprintf "%s: message %S, the table says %S" here failure.message expected ]
      in
      let retry =
        if failure.retryable = row.retryable then []
        else
          [
            Printf.sprintf "%s: retryable %b, the table says %b" here failure.retryable
              row.retryable;
          ]
      in
      let naming =
        if failure.provider = adapter.name then []
        else [ Printf.sprintf "%s: provider names %S" here failure.provider ]
      in
      let leak =
        if contains ~haystack:(Provider.render_error failure) ~needle:probe_key then
          [
            Printf.sprintf "%s: the request key leaked into %S" here (Provider.render_error failure);
          ]
        else if contains ~haystack:failure.message ~needle:probe_key then
          [ Printf.sprintf "%s: the key is in the message" here ]
        else []
      in
      kind @ wording @ retry @ naming @ leak

let () =
  A.(
    run "seekwright/provider-contract"
      [
        ( "the Failures table, over every HTTP adapter",
          List.map
            (fun adapter ->
              A.test_case (Printf.sprintf "%s honours the failure rows" adapter.name) `Quick
                (fun () ->
                  let problems =
                    List.concat_map
                      (fun row ->
                        List.concat_map
                          (fun probe -> problems adapter row probe)
                          (probes_for adapter row))
                      rows
                  in
                  match problems with
                  | [] -> ()
                  | found ->
                      A.failf "%s departs from the Failures table:@\n%s" adapter.name
                        (String.concat "\n" found)))
            adapters );
        ( "the adapter set",
          [
            A.test_case "every adapter module on disk is driven here" `Quick (fun () ->
                (* The guard the Python suite runs against its provider
                      directory: a new adapter that skips this suite skips the
                      contract, and a name driven here that no longer exists
                      tests nothing. [dune] and [dune-project] are not modules,
                      [mcp_client] is the client the MCP-backed adapters share
                      rather than an adapter, and [exa] is one of those
                      MCP-backed names — its status rows are the shared
                      client's, pinned in [test_mcp_client.ml], so neither owes
                      a row here. *)
                let on_disk =
                  Array.to_list (Sys.readdir "../lib/providers")
                  |> List.filter (fun name -> Filename.check_suffix name ".ml")
                  |> List.map Filename.chop_extension
                  |> List.filter (fun name -> name <> "mcp_client" && name <> "exa")
                  |> List.sort Stdlib.compare
                in
                let driven = List.map (fun a -> a.name) adapters |> List.sort Stdlib.compare in
                A.(check (list string)) "adapters on disk vs driven" on_disk driven);
            A.test_case "the table's rows are all driven" `Quick (fun () ->
                (* Six shared rows plus the quota row's kind. A row dropped
                      from [rows] would leave an adapter free to skip it. *)
                A.(check int) "rows driven" 7 (List.length rows));
          ] );
      ])
