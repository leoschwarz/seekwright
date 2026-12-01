module Config = Seekwright.Config
module Health = Seekwright.Health
module Log = Seekwright.Log
module Provider = Seekwright.Provider
module Algolia = Seekwright_providers.Algolia
module Freeserp = Seekwright_providers.Freeserp
module Anysearch = Seekwright_providers.Anysearch
module Scrappa = Seekwright_providers.Scrappa
module Searxng = Seekwright_providers.Searxng
module Serper = Seekwright_providers.Serper
module Synthetic = Seekwright_providers.Synthetic
module Tavily = Seekwright_providers.Tavily
module Tinyfish = Seekwright_providers.Tinyfish
module Linkup = Seekwright_providers.Linkup
module Search1api = Seekwright_providers.Search1api
module Serpapi = Seekwright_providers.Serpapi
module Querit = Seekwright_providers.Querit
module Deepseek = Seekwright_providers.Deepseek
module Exa = Seekwright_providers.Exa
module Parallel = Seekwright_providers.Parallel

let ( let* ) = Result.bind

type credential =
  | No_credential
  | Header of { header : string; prefix : string }
  | App_id_and_key of { id_header : string; key_header : string }
  | Key_in_query of string

type prerequisite = Api_key | Config_url | App_id | Index

type cost_model =
  | Flat
  | Extra_results of { first : int; per_extra_1k : float }
  | Credit_multiplier of { over : int; multiplier : int }

type endpoint_source = Fixed_uri of Uri.t | Url_override of Uri.t | Url_required | Algolia_index

type args = {
  net : Provider.Net.t;
  now : unit -> float;
  key : string option;
  endpoint : Uri.t;
  entry : Config.provider_config;
  cost_for : int -> float;
  snippet_chars : int;
  text_chars : int;
  log : Log.log option;
}

type build =
  | Adapter of (args -> Provider.t)
  | Adapter_session of (args -> Provider.session)
  | Deferred of string

type probe_source = No_probe | Probe of (Config.t -> string option -> string option)

type row = {
  name : Config.name;
  build : build;
  endpoint : endpoint_source;
  credential : credential;
  requires : prerequisite list;
  default_cost : float option;
  cost_model : cost_model;
  timeout_floor : float;
  probe : probe_source;
  ocaml_live_tested : bool;
}

let make_row ~name ~endpoint ~build ?(credential = No_credential) ?(requires = [ Api_key ])
    ?(default_cost = Some 0.0) ?(cost_model = Flat) ?(timeout_floor = 0.0) ?(probe = No_probe)
    ?(ocaml_live_tested = false) () =
  {
    name;
    build;
    endpoint;
    credential;
    requires;
    default_cost;
    cost_model;
    timeout_floor;
    probe;
    ocaml_live_tested;
  }

(* A probe at the adapter's own endpoint. The URL is that URI with the probe's
   query added, so a probe can never ask a host the adapter does not dial; the
   headers come from the row's credential, never from here. *)
let probe_at ?(query = []) (uri : Uri.t) =
  Probe
    (Health.probe_endpoint_const
       (Uri.to_string (if query = [] then uri else Uri.with_query uri query)))

(* [serpapi]'s probe: the endpoint the adapter dials, with the key in the query
   string because that is the shape this vendor documents. The key rides the URL
   and never a header, which is why {!Seekwright.Provider.redact_url} is the
   reduction every line naming one of these URLs must pass through. *)
let serpapi_probe (uri : Uri.t) = Probe (Health.serpapi_endpoint ~base:(Uri.to_string uri))

let key_header header = Header { header; prefix = "" }
let bearer = Header { header = "Authorization"; prefix = "Bearer " }

(* Linkup's [output_type] config key and the adapter's payload choice are the same
   closed pair, spelled differently: [Config.show_output_kind] is what the endpoint
   sees, the sum type is what decides which parse runs. A total match here is what
   keeps a widened config enum from reaching the adapter as an unclassified string. *)
let linkup_output = function
  | Config.Sourced_answer -> Linkup.Sourced_answer
  | Config.Search_results -> Linkup.Search_results

(* A row that declares [Api_key] reaches its builder only after two guards have
   passed: [Config] makes an enabled name with no key startup-fatal, and
   {!missing_prerequisite} declines the name before the builder is asked. So [None]
   here means an invariant above the rows has already been broken — and the answer is
   to say so at the row that noticed, rather than to dial a vendor with an empty
   credential and read its 401. The option stays in {!args} because a keyless row's
   builder {i} must see [None]: that is what keeps [exa:free] anonymous while [exa]
   spends the same variable. *)
let require_key name args =
  match args.key with
  | Some key -> key
  | None -> invalid_arg (Printf.sprintf "Registry: %s was built with no key" name)

(* The same invariant as {!require_key}: the row declares the prerequisite,
   {!missing_prerequisite} declines the name before the builder is asked, and an
   empty value would turn a config mistake into a request to a host the grant was
   never meant to allow. [App_id] names the DSN host's left half as well as the
   header, so this one reads the config entry rather than the environment. *)
let require_setting name setting value =
  match value with
  | Some value -> value
  | None -> invalid_arg (Printf.sprintf "Registry: %s was built with no %s" name setting)

let rows =
  [
    (* The DSN host {i is} the deployment: [app_id] names it, [index] names what is
       searched, and both are config rather than a constant. [hitsPerPage] is
       malformed in the probe on purpose — a valid bodyless GET would run a search,
       and every search bills the monthly quota. The builder gets the destination
       from {!args} and the Application-ID from the same config reading, so the
       host in the request, the host in the header and the host in the grant are
       one derivation ({!Algolia.endpoint_of_deployment}) three ways. *)
    make_row ~name:"algolia" ~endpoint:Algolia_index
      ~credential:
        (App_id_and_key { id_header = "x-algolia-application-id"; key_header = "x-algolia-api-key" })
      ~requires:[ Api_key; App_id; Index ] ~default_cost:(Some 0.50)
      ~probe:(Probe Health.algolia_endpoint)
      ~build:
        (Adapter
           (fun a ->
             Algolia.make ~cost_for:a.cost_for ~snippet_chars:a.snippet_chars
               ~app_id:(require_setting "algolia" "app_id" a.entry.Config.app_id)
               ?title_attr:a.entry.Config.title_attr ?url_attr:a.entry.Config.url_attr
               ?snippet_attr:a.entry.Config.snippet_attr ~key:(require_key "algolia" a)
               ~endpoint:a.endpoint ~net:a.net ()))
      ();
    (* Keyless and priced at zero, but built only because this config named it:
       the explicit-only stance keeps it out of the keyless default and the free
       set, so this row is the only route to the adapter. Its endpoint is
       POST-only, so the bodyless probe proves the network path and the live test
       proves the contract. *)
    make_row ~name:"anysearch" ~endpoint:(Fixed_uri Anysearch.endpoint) ~requires:[]
      ~probe:(probe_at Anysearch.endpoint) ~ocaml_live_tested:true
      ~build:
        (Adapter
           (fun a ->
             Anysearch.make ~cost_for:a.cost_for ~snippet_chars:a.snippet_chars ~net:a.net ()))
      ();
    (* Keyed, and the only name here with no free tier to be keyed {i despite}:
       billed per successful request. It is also the one name that fills [snippet]
       {i and} [text] — the query fold and the 128-codepoint limit are the
       adapter's, recorded in F5.5. *)
    make_row ~name:"deepseek"
      ~endpoint:(Fixed_uri (Uri.of_string "https://api.deepseek.com/v1/tools/search"))
      ~credential:bearer ~default_cost:(Some 0.75)
      ~probe:(probe_at (Uri.of_string "https://api.deepseek.com/v1/tools/search"))
      ~build:
        (Adapter
           (fun a ->
             Deepseek.make ~cost_for:a.cost_for ~snippet_chars:a.snippet_chars
               ~text_chars:a.text_chars ~key:(require_key "deepseek" a) ~now:a.now ~net:a.net ()))
      ();
    (* Billed Exa, which still spends the free tier first ([TieredExaProvider]):
       without a key there is no billed fallback, and without a free tier the key
       is what spends. The floor is the MCP handshake's headroom; the [url]
       override and [free_cooldown_seconds] are the two keys its builder reads. *)
    make_row ~name:"exa" ~endpoint:(Url_override Exa.default_uri) ~credential:bearer
      ~default_cost:(Some 7.00) ~timeout_floor:30.0
      ~cost_model:(Extra_results { first = 10; per_extra_1k = 1.0 })
      ~build:
        (Adapter_session
           (fun a ->
             Exa.make_tiered ~cost_for:a.cost_for ~text_chars:a.text_chars
               ~cooldown_seconds:a.entry.Config.free_cooldown_seconds ~now:a.now ?log:a.log
               ~key:(require_key "exa" a) ~uri:a.endpoint ~net:a.net ()))
      ();
    (* Exa's MCP endpoint reached anonymously: the one row that fixes its price at
       zero rather than offering it as a default, and the one name whose key is
       never read even when the environment holds one. No ladder behind it, because
       it cannot bill. *)
    make_row ~name:"exa:free" ~endpoint:(Url_override Exa.default_uri) ~requires:[]
      ~default_cost:None ~timeout_floor:30.0
      ~cost_model:(Extra_results { first = 10; per_extra_1k = 1.0 })
      ~ocaml_live_tested:true
      ~build:
        (Adapter_session
           (fun a ->
             Exa.make_mcp ~cost_for:a.cost_for ~name:"exa:free" ~text_chars:a.text_chars
               ~uri:a.endpoint ~net:a.net ()))
      ();
    (* Keyless — no account, no key, no card — and priced at zero: nothing about a
       call here can bill. The probe names [index=web] because that index is not
       this endpoint's default, and a probe of the wrong index proves the wrong
       thing. *)
    make_row ~name:"freeserp" ~endpoint:(Fixed_uri Freeserp.endpoint) ~requires:[]
      ~probe:(probe_at ~query:[ ("index", [ "web" ]); ("q", [ "probe" ]) ] Freeserp.endpoint)
      ~ocaml_live_tested:true
      ~build:
        (Adapter
           (fun a ->
             Freeserp.make ~cost_for:a.cost_for ~snippet_chars:a.snippet_chars ~now:a.now ~net:a.net
               ()))
      ();
    (* An answer-or-results API whose [depth] is a ~10x cost cliff, so the rung is
       operator-configured and never model-chosen; [20s] is the deep-rung budget.
       Both keys decide the payload shape as much as the price, so the row maps
       the config pair onto the adapter's own sum type rather than passing the
       vendor's words through a string comparison. *)
    make_row ~name:"linkup" ~endpoint:(Fixed_uri Linkup.endpoint) ~credential:bearer
      ~default_cost:(Some 6.00) ~timeout_floor:20.0 ~probe:(probe_at Linkup.endpoint)
      ~build:
        (Adapter
           (fun a ->
             Linkup.make ~cost_for:a.cost_for ~snippet_chars:a.snippet_chars ~depth:a.entry.depth
               ~output:(linkup_output a.entry.output_type)
               ~key:(require_key "linkup" a) ~now:a.now ~net:a.net ()))
      ();
    (* Keyed despite the free tier — it is an account quota, and the key names
       whose quota a search spends. REST, not the authenticated MCP, is the surface
       that carries the filter fields, and [mode] is the preset that decides price. *)
    make_row ~name:"parallel" ~endpoint:(Fixed_uri Parallel.endpoint)
      ~credential:(key_header "x-api-key") ~default_cost:(Some 1.00)
      ~probe:(probe_at Parallel.endpoint)
      ~build:
        (Adapter
           (fun a ->
             Parallel.make ~cost_for:a.cost_for ~text_chars:a.text_chars ~mode:a.entry.Config.mode
               ~key:(require_key "parallel" a) ~now:a.now ~net:a.net ()))
      ();
    (* Keyless anonymous hosted MCP, priced at zero like [exa:free], and proven by
       its MCP handshake rather than a bodyless GET — the readiness contract's
       vocabulary cannot drive a handshake, so its {!Provider.session.warmup} is
       the proof this row carries instead. *)
    make_row ~name:"parallel:free" ~endpoint:(Url_override Parallel.mcp_uri) ~requires:[]
      ~timeout_floor:30.0
      ~ocaml_live_tested:true
        (* [ParallelMcpProvider] is a subclass of [ExaMcpProvider] in the oracle, so
         its [cost_for] is Exa's rung and this row spells the same shape; a config
         [cost_per_1k] on this name would buy the rung, which is why the row models
         it rather than calling the name flat. *)
      ~cost_model:(Extra_results { first = 10; per_extra_1k = 1.0 })
      ~build:
        (Adapter_session
           (fun a ->
             Parallel.make_mcp ~cost_for:a.cost_for ~name:"parallel:free" ~text_chars:a.text_chars
               ~uri:a.endpoint ~net:a.net ()))
      ();
    (* Keyed despite the 1,000 free calls/month for the metered-quota reason;
       [default_cost] is the free plan and the PAYG tier corrects it in config. *)
    make_row ~name:"querit"
      ~endpoint:(Fixed_uri (Uri.of_string "https://api.querit.ai/v1/search"))
      ~credential:bearer
      ~probe:(probe_at (Uri.of_string "https://api.querit.ai/v1/search"))
      ~build:
        (Adapter
           (fun a ->
             Querit.make ~cost_for:a.cost_for ~snippet_chars:a.snippet_chars
               ~key:(require_key "querit" a) ~net:a.net ()))
      ();
    (* A scraping backend, not a cached SERP index: slower than [serper] on the same
       query, which is what the 15-second floor buys. One credit per request on
       every endpoint, so the row is [Flat] where [serper] above is not, and the
       cheapest figure in the table. *)
    make_row ~name:"scrappa" ~endpoint:(Fixed_uri Scrappa.endpoint)
      ~credential:(key_header "x-api-key") ~default_cost:(Some 0.30) ~timeout_floor:15.0
      ~probe:(probe_at Scrappa.endpoint)
      ~build:
        (Adapter
           (fun a ->
             Scrappa.make ~cost_for:a.cost_for ~snippet_chars:a.snippet_chars
               ~key:(require_key "scrappa" a) ~net:a.net ()))
      ();
    (* Keyed despite the 100 free credits: a metered allowance is a billable quota.
       The figure is the entry Basic plan's rate; a cheaper plan corrects it. *)
    make_row ~name:"search1api"
      ~endpoint:(Fixed_uri (Uri.of_string "https://api.search1api.com/search"))
      ~credential:bearer ~default_cost:(Some 0.76)
      ~probe:(probe_at (Uri.of_string "https://api.search1api.com/search"))
      ~build:
        (Adapter
           (fun a ->
             Search1api.make ~cost_for:a.cost_for ~snippet_chars:a.snippet_chars
               ~key:(require_key "search1api" a) ~net:a.net ()))
      ();
    (* A metasearch instance queries its upstream engines live, so it answers at
       scraper speed, not SERP-API speed: the 15-second floor. The instance is
       config, with no default and no key — and the key stays absent whatever the
       environment holds, because this name's grant is to the operator's own host.
       Its builder gets the destination from {!args} rather than re-reading the
       config key, so the URL it dials and the entry its grant allows are the one
       reading of one value. *)
    make_row ~name:"searxng" ~endpoint:Url_required ~requires:[ Config_url ] ~timeout_floor:15.0
      ~probe:(Probe Health.searxng_endpoint)
      ~build:
        (Adapter
           (fun a ->
             Searxng.make ~cost_for:a.cost_for ~snippet_chars:a.snippet_chars ~endpoint:a.endpoint
               ~net:a.net ()))
      ();
    (* Keyed despite the 250 searches/month free tier. The documented request puts
       the key in the {i query string}, so this is the one row whose credential is
       not a header — and the one name for which a URL that reaches a log or an
       error must be reduced to its host first. *)
    make_row ~name:"serpapi"
      ~endpoint:(Fixed_uri (Uri.of_string "https://serpapi.com/search"))
      ~credential:(Key_in_query "api_key")
      ~probe:(serpapi_probe (Uri.of_string "https://serpapi.com/search"))
      ~build:
        (Adapter
           (fun a ->
             Serpapi.make ~cost_for:a.cost_for ~snippet_chars:a.snippet_chars
               ~key:(require_key "serpapi" a) ~net:a.net ()))
      ();
    (* An API with its own SERP cache, not a scrape: the policy timeout is enough,
       and its header spelling is the vendor's own. The one name whose per-query figure doubles past
       ten results — two credits for more than ten — so [--check --live] and the caller's notice
       both report the search that actually bills. *)
    make_row ~name:"serper" ~endpoint:(Fixed_uri Serper.endpoint)
      ~credential:(key_header "X-API-KEY") ~default_cost:(Some 1.00)
      ~cost_model:(Credit_multiplier { over = 10; multiplier = 2 })
      ~probe:(probe_at Serper.endpoint)
      ~build:
        (Adapter
           (fun a ->
             Serper.make ~cost_for:a.cost_for ~snippet_chars:a.snippet_chars
               ~key:(require_key "serper" a) ~net:a.net ()))
      ();
    (* A subscription vendor's search endpoint: the key names the account whose
       hourly search quota a call spends, and the vendor publishes no per-call
       price, so the row fixes no figure and the operator's [cost_per_1k] is the
       only one. The endpoint is POST-only, so the bodyless probe proves the
       network path and the live test would prove the contract. *)
    make_row ~name:"synthetic" ~endpoint:(Fixed_uri Synthetic.endpoint) ~credential:bearer
      ~probe:(probe_at Synthetic.endpoint)
      ~build:
        (Adapter
           (fun a ->
             Synthetic.make ~cost_for:a.cost_for ~snippet_chars:a.snippet_chars
               ~key:(require_key "synthetic" a) ~net:a.net ()))
      ();
    (* An API, not a scrape: normal timeout. The figure is the free-then-metered
       tier's rate. [search_depth] is pinned at [basic] inside the adapter rather
       than exposed as a setting on this row: [advanced] is a different price per
       search, and unlike [linkup]'s [depth] the vendor does not price it as a rung
       an operator turns. *)
    make_row ~name:"tavily" ~endpoint:(Fixed_uri Tavily.endpoint) ~credential:bearer
      ~default_cost:(Some 8.00) ~probe:(probe_at Tavily.endpoint)
      ~build:
        (Adapter
           (fun a ->
             Tavily.make ~cost_for:a.cost_for ~text_chars:a.text_chars ~key:(require_key "tavily" a)
               ~net:a.net ()))
      ();
    (* An API, not a scrape, and free but keyed: a metered allowance, so the key is
       what names whose allowance a search spends. *)
    make_row ~name:"tinyfish" ~endpoint:(Fixed_uri Tinyfish.endpoint)
      ~credential:(key_header "X-API-Key") ~probe:(probe_at Tinyfish.endpoint)
      ~build:
        (Adapter
           (fun a ->
             Tinyfish.make ~cost_for:a.cost_for ~snippet_chars:a.snippet_chars
               ~key:(require_key "tinyfish" a) ~net:a.net ()))
      ();
  ]

let row name = List.find_opt (fun r -> r.name = name) rows
let names = List.map (fun r -> r.name) rows
let is_built r = match r.build with Adapter _ | Adapter_session _ -> true | Deferred _ -> false

(* The one gate a destination passes before it becomes a grant entry. A config
   value is operator text, and an operator can write anything in it — including a
   URL whose userinfo carries a credential. So the failure names the {i key} and
   never echoes the value that failed. *)
let http_uri (uri : Uri.t) =
  match (Uri.scheme uri, Uri.host uri) with
  | Some ("http" | "https"), Some host when String.length host > 0 -> true
  | _ -> false

let absolute ~what raw =
  let uri = Uri.of_string raw in
  if http_uri uri then
    (* A URL is an address, not a credential: [SEEKWRIGHT_*] is the only place a
       key comes from, and a userinfo in an operator's [url] would ride every
       request as Basic auth. The refusal names the key and never echoes the
       value, which is the same rule [Provider.redact_url] exists for. *)
    match Uri.userinfo uri with
    | Some _ -> Error (Printf.sprintf "[providers.%s] url must not carry credentials" what)
    | None -> Ok uri
  else Error (Printf.sprintf "[providers.%s] url is not an absolute http(s) URL" what)

(* A present string, or [None] for the absent and the empty form: the oracle's
   [if not a.pc.url] guard treats both the same way. *)
let non_empty value = match value with Some v when String.length v > 0 -> Some v | _ -> None

let uri (row : row) (pc : Config.provider_config) =
  match row.endpoint with
  | Fixed_uri uri -> Ok uri
  | Url_override default -> (
      match pc.Config.url with None -> Ok default | Some raw -> absolute ~what:row.name raw)
  | Url_required -> (
      match non_empty pc.Config.url with
      | Some raw -> absolute ~what:row.name raw
      | None -> Error (Printf.sprintf "[providers.%s] url is not set" row.name))
  | Algolia_index -> (
      (* [app_id] and [index] are validated as a pair at config load; the guard is
         what narrows them to present strings here. The endpoint itself is the
         adapter's own derivation — one spelling of the host, read three ways by
         the request, the header and the grant. *)
      match (non_empty pc.Config.app_id, non_empty pc.Config.index) with
      | Some app_id, Some index -> Ok (Algolia.endpoint_of_deployment ~app_id ~index)
      | _ -> Error (Printf.sprintf "[providers.%s] app_id and index are not set" row.name))

(* The grant entry, through the seam's one URI-to-endpoint derivation: scheme
   pinned, host, and an explicit port when the URI carries one, so an override
   that says [:8443] allows that port and no other. *)
let grant_endpoint (row : row) (pc : Config.provider_config) =
  let* uri = uri row pc in
  if http_uri uri then Ok (Provider.policy_of_uri uri)
  else Error (Printf.sprintf "%s: its endpoint is not an absolute http(s) URL" row.name)

let timeout_seconds row ~policy_seconds = max policy_seconds row.timeout_floor

(* The rate the operator pays per thousand: their own figure when they wrote one, the row's default
   otherwise, and zero for a row that fixes no price. This is the figure [--check] prints. *)
let rate (row : row) (pc : Config.provider_config) =
  match row.default_cost with
  | None -> 0.0
  | Some default -> Option.value ~default pc.Config.cost_per_1k

(* The shape of the charge, applied to a rate of the caller's choosing. *)
let cost_of row ~cost_per_1k n =
  match row.cost_model with
  | Flat -> cost_per_1k /. 1000.
  (* The rung is Exa's shape, and the zero short-circuit is Exa's too: a name
     priced at zero cannot buy the extra results, whatever the count, and a row
     that billed the rung at a zero subscription would quote a free name. *)
  | Extra_results { first; per_extra_1k } ->
      if cost_per_1k = 0.0 then 0.0
      else
        let extra = float_of_int (max 0 (n - first)) in
        (cost_per_1k +. (extra *. per_extra_1k)) /. 1000.
  (* The vendor's rate is per thousand {i credits}, and a request past [over]
     results spends [multiplier] of them. Written as the vendor states it — the
     per-thousand figure, then the credit count — so it matches the vendor's own
     billing arithmetic bit for bit. *)
  | Credit_multiplier { over; multiplier } ->
      let credits = if n > over then multiplier else 1 in
      cost_per_1k /. 1000. *. float_of_int credits

(* The price an adapter is handed: this row's rate through this row's model. The one place a
   per-query figure comes from, which is what makes [--check --live]'s figure and the caller's
   [cost_usd] the same reading. *)
let price row pc = cost_of row ~cost_per_1k:(rate row pc)

(* The credential decision, in one place: a keyless row answers [None] whatever the
   environment holds, so [exa:free] stays anonymous while [exa] spends the same
   variable, and a [searxng] grant cannot acquire a header by accident. It reads
   no [{!Seekwright.Config.t}]: the variable is the provider name's, not a
   configuration's. *)
let key_for row = if List.mem Api_key row.requires then Config.api_key row.name else None

let missing_prerequisite (row : row) (pc : Config.provider_config) =
  let missing =
    List.filter_map
      (fun need ->
        match need with
        | Api_key when Config.api_key row.name = None ->
            Some (Printf.sprintf "no %s in the environment" (Config.api_key_env_var row.name))
        | Config_url when non_empty pc.Config.url = None ->
            Some (Printf.sprintf "[providers.%s] url is not set" row.name)
        | App_id when non_empty pc.Config.app_id = None ->
            Some (Printf.sprintf "[providers.%s] app_id is not set" row.name)
        | Index when non_empty pc.Config.index = None ->
            Some (Printf.sprintf "[providers.%s] index is not set" row.name)
        | _ -> None)
      row.requires
  in
  match missing with [] -> None | reasons -> Some (String.concat "; " reasons)

(* A probe authenticates the way its adapter does, or the probe proves a
   credential path nothing dispatches uses. [Key_in_query] contributes no header:
   that key is already in the URL, which is why {!Seekwright.Provider.redact_url}
   is what any line naming that URL must go through. *)
let probe_headers credential : Config.t -> string option -> (string * string) list =
  match credential with
  | No_credential | Key_in_query _ -> fun _config _key -> []
  | Header { header; prefix } -> Health.probe_headers_const ~prefix header
  | App_id_and_key _ -> Health.algolia_headers

let probe_spec row =
  match row.probe with
  | No_probe -> Health.no_probe
  | Probe endpoint -> { Health.endpoint; headers = probe_headers row.credential }
