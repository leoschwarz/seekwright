module Caps = Mcp_caps
module Model = Seekwright.Model
module Provider = Seekwright.Provider

let name = "synthetic"

let endpoint = Uri.of_string "https://api.synthetic.new/v2/search"

(* The documented request carries one field, so every filter the caller passed
   has no field to ride: the notice below is the only thing between a caller
   that asked for a domain and the belief that it got one. *)
let request_body (q : Provider.search_query) =
  Yojson.Safe.to_string (`Assoc [ ("query", `String q.Model.query) ])

let parse ~snippet_chars data ~limit =
  Provider.map_records ~list_path:[ "results" ] ~url_field:"url" ~title_field:"title"
    ~snippet_field:"text" ~snippet_chars
    ~date:(Provider.Json.string_field "published")
    ~limit data

(* 429 is the hourly search quota; 402 is the vendor's payment-required row. *)
let check_status =
  Provider.check_status ~provider:name ~quota:[ 402; 429 ]
    ~quota_message:"rate limited or the hourly search quota is exhausted"

let search ~cost_for ~snippet_chars ~key (net : Provider.Net.t) (q : Provider.search_query) =
  Provider.http_search ~provider:name ~net ~status:check_status
    ~request:
      {
        Caps.Authority.Net.meth = `POST;
        uri = endpoint;
        headers = [ ("Authorization", "Bearer " ^ key); ("Content-Type", "application/json") ];
        body = Some (request_body q);
      }
    ~cost_for ~parse:(parse ~snippet_chars)
    ~notice:(fun q _data ->
      Provider.ignored_constraints q ~domains:false ~dates:false ~geo:false ~language:None
        ~safety:false ~drops_exclude_domains:false)
    q

let make ~cost_for ?(snippet_chars = 500) ~key ~net () : Provider.t =
  (module struct
    let name = name
    let search = search ~cost_for ~snippet_chars ~key net

    (* Shared network grant; must not be closed by adapter instance. *)
    let aclose () = ()
  end : Provider.S)
