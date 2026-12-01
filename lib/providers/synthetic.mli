(** Synthetic — keyed web search on a metered subscription.

    Endpoint: [POST https://api.synthetic.new/v2/search] with a bearer token. The documented request
    carries one field ([query]) and the answer carries [results[]] with [url], [title], [text] and
    [published].

    No filter has a field to ride, so a caller that passed one is told, in the response's notice,
    that the constraint was ignored. The vendor publishes no per-call price: the key names the
    subscription whose hourly search quota a call spends, and the caller's [max_results] is applied
    here because the endpoint has no count parameter. *)

val name : string
(** ["synthetic"], the config key and the [provider] every response names. *)

val endpoint : Uri.t
(** [https://api.synthetic.new/v2/search]. *)

val make :
  cost_for:(int -> float) ->
  ?snippet_chars:int ->
  key:string ->
  net:Seekwright.Provider.Net.t ->
  unit ->
  Seekwright.Provider.t
(** Constructs the Synthetic provider. [cost_for], [key], and [net] are mandatory. *)

val parse : snippet_chars:int -> Yojson.Safe.t -> limit:int -> Seekwright.Provider.hit list
(** Parses hits from [results[]]. *)
