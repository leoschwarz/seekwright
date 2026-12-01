(** Append-only capture of fetched pages: the raw body and the full extraction,
    written one record per read behind an {!Mcp_caps.Authority.Fs} grant.

    It is the operator's corpus for later evaluation of the extraction backend
    — the input (the page's raw bytes) and the output (this port's extraction of
    them) side by side. It records only what the {i local} reader fetches and
    extracts; a page served by a keyed fallback rung is a vendor's answer, not
    this port's extraction, and so is outside what a corpus of the extractor's
    own output is for. A record over the write ceiling is dropped, and the sink
    is fire-and-forget, so a dropped record never slows or fails the fetch it
    would have recorded. *)

type t

val default_max_entries : int
(** The written root's listing ceiling for a capture directory: a corpus is many
    more files than the page cache's ten-thousand-page window, so it sits well
    above that. It caps [list_dir], not a write. *)

val create :
  fs:Mcp_caps.Authority.Fs.t ->
  ?now:(unit -> float) ->
  ?log:(string -> unit) ->
  unit ->
  t
(** [create ~fs ?now ?log ()] builds a capture on the grant [fs]. [now] stamps
    each record; [log], when supplied, is named with the URL of a record the
    grant refused, so a corpus that has hit its ceiling tells the operator, and
    without one a refused write is the silent drop the module's contract states. *)

val record :
  t ->
  url:string ->
  content_type:string option ->
  status:int ->
  body:string ->
  extracted:Extractor.extract_result ->
  backend:string ->
  bool
(** [record ~url ~content_type ~status ~body ~extracted ~backend] writes one JSON
    document to the capture directory: the URL, the media type the read
    reported, the status, [backend] the extraction ran under, the full
    [extracted] result (not the window the caller will see), and [body], the
    page's raw bytes as the grant delivered them. Returns whether the record
    was written. *)
