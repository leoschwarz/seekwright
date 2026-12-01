(** Append-only capture of fetched pages: the bytes the extractor was given and the full extraction,
    written one record per read behind an {!Mcp_caps.Authority.Fs} grant.

    It is the operator's corpus for later evaluation of the extraction backend — the input (the
    bytes the reader read) and the output (this port's extraction of them) side by side. It records
    only what the {i local} reader fetched and extracted; a page served by a keyed fallback rung is
    a vendor's answer, not this port's extraction, and so is outside what a corpus of the
    extractor's own output is for. A page answered by the page cache is not recorded either: the
    corpus holds what was fetched, not what was already on disk.

    A record over the write ceiling is dropped, and the refusal is reported through [create]'s
    [dropped] callback rather than swallowed — the corpus is the operator's to evaluate, and a hole
    in it that nobody was told about is a corpus that cannot be evaluated. The write itself is
    synchronous: the read waits for it, as it waits for the page cache's own write, and a refused
    record is never the read's failure. *)

type t

val default_max_entries : int
(** The written root's listing ceiling for a capture directory: a corpus is many more files than the
    page cache's ten-thousand-page window, so it sits well above that. It caps [list_dir], not a
    write. *)

val create :
  fs:Mcp_caps.Authority.Fs.t -> ?now:(unit -> float) -> ?dropped:(string -> unit) -> unit -> t
(** [create ~fs ?now ?dropped ()] builds a capture on the grant [fs]. [now] stamps each record;
    [dropped], when supplied, is handed the URL of a record the grant refused, so a corpus that has
    hit its ceiling tells the operator which page was lost. Without one a refused write is the
    silent drop this module's contract states. *)

val record :
  t ->
  url:string ->
  content_type:string option ->
  status:int ->
  body:string ->
  extracted:Extractor.extract_result ->
  backend:string ->
  bool
(** [record ~url ~content_type ~status ~body ~extracted ~backend] writes one JSON document to the
    capture directory: the URL, the media type the read reported, the status, [backend] the
    extraction ran under, the full [extracted] result (not the window the caller will see), and
    [body], the bytes the extractor was given — the page as the download ceiling left it, which is
    what the extraction saw and therefore what the record pairs with. Returns whether the record was
    written. *)
