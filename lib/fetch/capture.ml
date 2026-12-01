module Fs = Mcp_caps.Authority.Fs
module E = Extractor

(* The entry ceiling a capture directory carries: a corpus holds many more files
   than the page cache's ten-thousand-page window, so it sits well above that.
   It is the written root's [max_entries], not a byte figure. *)
let default_max_entries = 100_000

type t = {
  fs : Fs.t;
  now : unit -> float;
  log : string -> unit;
}

let create ~fs ?now ?log () =
  { fs; now = Option.value ~default:(fun () -> 0.0) now; log = Option.value ~default:(fun _ -> ()) log }

(* One record per read. The name mixes the URL with the microsecond the read
   was captured, so two fetches of the same page within a second — the corpus's
   own point, a page that changes — are distinct files rather than one that
   overwrites the other. The URL is hashed rather than spelled, for the reason
   the page cache's entry name does: a model-supplied string is never a path. *)
let record_json t ~url ~content_type ~status ~body ~extracted ~backend =
  let open Yojson.Safe in
  let ystr = function Some s -> `String s | None -> `Null in
  `Assoc
    [
      ("url", `String url);
      ("content_type", ystr content_type);
      ("status", `Int status);
      ("backend", `String backend);
      ("captured_at", `Float (t.now ()));
      ( "extracted",
        `Assoc
          [
            ("text", `String extracted.E.text);
            ("title", ystr extracted.E.title);
            ("total_chars", `Int extracted.E.total_chars);
            ("path_addressable", `Bool extracted.E.path_addressable);
          ] );
      ("raw", `String body);
    ]

let record t ~url ~content_type ~status ~body ~extracted ~backend =
  let microseconds = Int64.to_string (Int64.of_float (floor (t.now () *. 1e6))) in
  let name = Digestif.SHA256.to_hex (Digestif.SHA256.digest_string (url ^ "\000" ^ microseconds)) ^ ".json" in
  match Fs.atomic_write t.fs ~path:name ~contents:(Yojson.Safe.to_string (record_json t ~url ~content_type ~status ~body ~extracted ~backend)) with
  | Ok () -> true
  | Error _ ->
      t.log ("capture: " ^ url ^ " was not written; the capture directory has reached its ceiling");
      false
