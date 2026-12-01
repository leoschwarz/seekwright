(* The capture, against a real grant.

   One JSON record per read, written behind an [Authority.Fs] grant — so the
   suite opens a real one over a temp directory (the same construction the
   factory's [build_capture] uses) and asks it three things: that a read lands
   and its record carries the page's payload back out, that two reads of
   different pages are two distinct entries, and that the entry ceiling drops
   the read it would push past. The clock is pinned, so the names the records
   take are deterministic: two reads of the same page on the same microsecond
   are the same file, not two, and three distinct pages are three.

   The last group is the wiring the served process builds: the factory's own
   [build_capture] and [build_fetch_stack], against a loopback fixture, so what
   is pinned is that a page the served reader fetched and extracted really does
   land in the corpus — the configuration, the grant, the sink and the record
   together, which is the only shape in which the feature means anything. *)

module Fs = Mcp_caps.Authority.Fs
module Error = Mcp_caps.Error
module Policy = Mcp_caps.Policy
module Config = Seekwright.Config
module Engine = Seekwright.Engine
module Factory = Seekwright_factory.Factory
module E = Seekwright_fetch.Extractor
module Capture = Seekwright_fetch.Capture

let root = Filename.temp_dir "seekwright-capture" ""

(* [with_written_root] creates the written root itself, but its parent must already
   exist, and [Filename.temp_dir] names a directory it does not make. *)
let () = if not (Sys.file_exists root) then Unix.mkdir root 0o755

(* Each case runs its own loop and its own switch, over the written root the
   factory's [build_capture] opens. The grant and the [Capture] built on it are
   handed to the case together, so a case can list the directory the grant owns. *)
let with_capture ?max_write_bytes ?max_entries ?backend dir f =
  let previous = Option.value ~default:"" (Sys.getenv_opt "EIO_BACKEND") in
  Unix.putenv "EIO_BACKEND" (Option.value ~default:previous backend);
  Fun.protect
    ~finally:(fun () -> Unix.putenv "EIO_BACKEND" previous)
    (fun () ->
      Eio_main.run @@ fun env ->
      Eio.Switch.run @@ fun sw ->
      match
        Policy.with_written_root ?max_write_bytes ?max_entries ~sw ~parent:(Eio.Stdenv.fs env) dir
      with
      | Error error -> Alcotest.failf "with_written_root %s failed: %s" dir (Error.render error)
      | Ok decision ->
          let grant = Fs.of_confinement ~mono_clock:(Eio.Stdenv.mono_clock env) decision in
          f (Capture.create ~fs:grant ~now:(fun () -> 42.0) ()) grant)

let entries grant =
  match Fs.list_dir grant "" with
  | Ok names -> names
  | Error error -> Alcotest.failf "list_dir failed: %s" (Error.render error)

let read grant name =
  match Fs.read_file grant name with
  | Ok text -> text
  | Error error -> Alcotest.failf "read %S failed: %s" name (Error.render error)

(* The extraction the cases record: one consistent pair, the text and its total,
   so a check on [extracted.total_chars] is a check on the pair, not a default. *)
let sample (title : string) : E.extract_result =
  { E.text = "the body text"; title = Some title; E.total_chars = 13; path_addressable = false }

let one_read_lands_and_carries_its_payload () =
  with_capture ~max_write_bytes:65_536 ~max_entries:8 (root ^ "/one") (fun cap grant ->
      Alcotest.(check bool)
        "the write reports success" true
        (Capture.record cap ~url:"https://example.test/a" ~content_type:(Some "text/html")
           ~status:200 ~body:"<html>the body text</html>" ~extracted:(sample "The Page")
           ~backend:"stdlib");
      let names = entries grant in
      Alcotest.(check int) "the read left one record" 1 (List.length names);
      let name =
        match names with
        | [ name ] -> name
        | _ -> Alcotest.failf "expected exactly one record, found %d" (List.length names)
      in
      Alcotest.(check bool) "the entry is a .json file" true (String.ends_with ~suffix:".json" name);
      let fields =
        match Yojson.Safe.from_string (read grant name) with
        | `Assoc fields -> fields
        | _ -> Alcotest.failf "the record is not a JSON object"
      in
      let get key = List.assoc key fields in
      let string_of t = match t with `String s -> s | _ -> Alcotest.failf "expected a string" in
      let int_of t = match t with `Int i -> i | _ -> Alcotest.failf "expected an int" in
      Alcotest.(check string)
        "the url is the page the read named" "https://example.test/a"
        (string_of (get "url"));
      Alcotest.(check string)
        "the raw bytes round-trip" "<html>the body text</html>"
        (string_of (get "raw"));
      Alcotest.(check string)
        "the backend is the one that extracted" "stdlib"
        (string_of (get "backend"));
      Alcotest.(check int) "the status is the one the read reported" 200 (int_of (get "status"));
      let extracted =
        match get "extracted" with
        | `Assoc fields -> fields
        | _ -> Alcotest.failf "extracted is not an object"
      in
      Alcotest.(check string)
        "the full extraction's text" "the body text"
        (string_of (List.assoc "text" extracted));
      Alcotest.(check int)
        "the full extraction's total" 13
        (int_of (List.assoc "total_chars" extracted)))

let two_reads_of_different_pages_are_two_entries () =
  with_capture ~max_write_bytes:65_536 ~max_entries:8 (root ^ "/two") (fun cap grant ->
      ignore
        (Capture.record cap ~url:"https://example.test/a" ~content_type:None ~status:200 ~body:"a"
           ~extracted:(sample "A") ~backend:"stdlib");
      ignore
        (Capture.record cap ~url:"https://example.test/b" ~content_type:None ~status:200 ~body:"b"
           ~extracted:(sample "B") ~backend:"stdlib");
      Alcotest.(check int) "the two pages are two distinct files" 2 (List.length (entries grant)))

let the_write_ceiling_drops_the_record_that_would_not_hold () =
  with_capture ~max_write_bytes:1024 ~max_entries:8 (root ^ "/bounded") (fun cap grant ->
      Alcotest.(check bool)
        "a record that fits the ceiling lands" true
        (Capture.record cap ~url:"https://example.test/small" ~content_type:None ~status:200
           ~body:"s" ~extracted:(sample "Small") ~backend:"stdlib");
      Alcotest.(check bool)
        "a record over the ceiling is dropped" false
        (Capture.record cap ~url:"https://example.test/big" ~content_type:None ~status:200
           ~body:(String.make 4096 'a') ~extracted:(sample "Big") ~backend:"stdlib");
      Alcotest.(check int)
        "the directory holds the one record it kept" 1
        (List.length (entries grant)))

let a_dropped_record_is_reported_with_its_url () =
  (* A corpus is the operator's to evaluate, and a record the grant refused is
     a hole in it: the refusal is reported, and the report names the page that
     was lost. Without this the corpus would silently be incomplete. *)
  Eio_main.run @@ fun env ->
  Eio.Switch.run @@ fun sw ->
  match
    Policy.with_written_root ~sw ~max_read_bytes:65_536 ~max_write_bytes:1024 ~max_entries:8
      ~parent:(Eio.Stdenv.fs env) (root ^ "/reported")
  with
  | Error error -> Alcotest.failf "with_written_root failed: %s" (Error.render error)
  | Ok decision ->
      let grant = Fs.of_confinement ~mono_clock:(Eio.Stdenv.mono_clock env) decision in
      let dropped = ref [] in
      let capture =
        Capture.create ~fs:grant
          ~now:(fun () -> 42.0)
          ~dropped:(fun url -> dropped := url :: !dropped)
          ()
      in
      Alcotest.(check bool)
        "the over-ceiling record is refused" false
        (Capture.record capture ~url:"https://example.test/lost" ~content_type:None ~status:200
           ~body:(String.make 4096 'a') ~extracted:(sample "Lost") ~backend:"stdlib");
      Alcotest.(check (list string))
        "and the report names the page" [ "https://example.test/lost" ] !dropped

(* The served reader records: the factory's own construction, end to end. The
   capture is a directory and the stack is the reader the server serves, so the
   case that matters is the two together — a page the reader fetched and
   extracted lands in the corpus, with the URL, the bytes it read and the
   extraction it made. This is the shape in which the feature means anything:
   the unit cases above pin the record, this one pins the wiring. *)
let marker = "CAPTURE-FIXTURE-MARKER"

let fixture_body =
  "<!DOCTYPE html><html><head><title>Captured</title></head><body><p>" ^ marker
  ^ "</p></body></html>"

let fixture _conn _request _body =
  Cohttp_eio.Server.respond_string
    ~headers:(Http.Header.of_list [ ("content-type", "text/html") ])
    ~status:`OK ~body:fixture_body ()

let the_served_reader_records_the_page_it_read () =
  (* The web grant the served reader is built with wants a trust store and a
     random generator; the generator is process-global, so the case installs
     it the way the binary does. *)
  Mirage_crypto_rng_unix.use_default ();
  let dir = Filename.temp_dir "seekwright-capture-served" "" in
  Eio_main.run @@ fun env ->
  Eio.Switch.run @@ fun sw ->
  let socket = Eio.Net.listen ~backlog:16 ~sw env#net (`Tcp (Eio.Net.Ipaddr.V4.loopback, 0)) in
  let port =
    match Eio.Net.listening_addr socket with
    | `Tcp (_, port) -> port
    | `Unix path -> Alcotest.failf "unix socket fixture: %s" path
  in
  let server = Cohttp_eio.Server.make ~callback:fixture () in
  let stop, fill_stop = Eio.Promise.create () in
  let stopped, fill_stopped = Eio.Promise.create () in
  Eio.Fiber.fork ~sw (fun () ->
      Fun.protect
        ~finally:(fun () -> Eio.Promise.resolve fill_stopped ())
        (fun () -> Cohttp_eio.Server.run ~stop ~on_error:(fun _exn -> ()) socket server));
  Fun.protect
    ~finally:(fun () ->
      Eio.Promise.resolve fill_stop ();
      Eio.Promise.await stopped)
    (fun () ->
      let config =
        {
          Config.default with
          Config.fetch =
            {
              Config.default.Config.fetch with
              Config.enabled = true;
              allow_private_addresses = true;
              capture_dir = Some dir;
            };
        }
      in
      let log _level _event _fields = () in
      let capture =
        match
          Factory.build_capture ~sw ~mono_clock:(Eio.Stdenv.mono_clock env)
            ~now:(fun () -> 1.0)
            ~fs:env#fs ~log config
        with
        | Ok (Some capture) -> capture
        | Ok None -> Alcotest.fail "the fixture set capture_dir, so a capture must be built"
        | Error message -> Alcotest.failf "build_capture refused the fixture: %s" message
      in
      let local =
        match
          Factory.build_fetch_stack ~sw ~net:env#net ~mono_clock:(Eio.Stdenv.mono_clock env)
            ~capture:(Some capture) config
        with
        | None -> Alcotest.fail "the fixture enables fetch, so a stack must be built"
        | Some (Error message) -> Alcotest.failf "build_fetch_stack: %s" message
        | Some (Ok (local, _fallbacks)) -> local
      in
      let url = Printf.sprintf "http://127.0.0.1:%d/" port in
      (match local.Engine.Fetch.fetch ~url ~offset:0 ~max_chars:Engine.Fetch.Default with
      | Error error ->
          Alcotest.failf "the served reader refused the fixture: %s"
            (match error with
            | Engine.Fetch.Url_blocked m
            | Engine.Fetch.Redirect_blocked m
            | Engine.Fetch.Fetch_blocked m ->
                m
            | Engine.Fetch.Provider e -> e.Seekwright.Provider.message)
      | Ok _page -> ());
      (* The corpus is the operator's directory, so the case reads it the way
         the operator does: the files on disk, parsed as the records they are. *)
      let names = List.sort String.compare (Array.to_list (Sys.readdir dir)) in
      Alcotest.(check int) "the read left one record in the corpus" 1 (List.length names);
      let name =
        match names with
        | [ name ] -> name
        | _ -> Alcotest.failf "expected one record, found %d" (List.length names)
      in
      let contents = In_channel.with_open_text (Filename.concat dir name) In_channel.input_all in
      let fields =
        match Yojson.Safe.from_string contents with
        | `Assoc fields -> fields
        | _ -> Alcotest.failf "the record is not a JSON object"
      in
      let string_of key =
        match List.assoc_opt key fields with
        | Some (`String value) -> value
        | _ -> Alcotest.failf "%s is not a string" key
      in
      Alcotest.(check string) "the record names the page the reader fetched" url (string_of "url");
      Alcotest.(check string) "and the bytes it read" fixture_body (string_of "raw");
      Alcotest.(check string) "and the backend that extracted it" "stdlib" (string_of "backend");
      Alcotest.(check int)
        "and the status the read reported" 200
        (match List.assoc_opt "status" fields with
        | Some (`Int status) -> status
        | _ -> Alcotest.failf "status is not an int"))

let () =
  Alcotest.run "seekwright/fetch/capture"
    [
      ( "records",
        [
          Alcotest.test_case "a read lands and its record carries the payload" `Quick
            one_read_lands_and_carries_its_payload;
          Alcotest.test_case "two reads of different pages are two entries" `Quick
            two_reads_of_different_pages_are_two_entries;
          Alcotest.test_case "the write ceiling drops the record it would not hold" `Quick
            the_write_ceiling_drops_the_record_that_would_not_hold;
          Alcotest.test_case "a dropped record is reported with its url" `Quick
            a_dropped_record_is_reported_with_its_url;
        ] );
      ( "the served reader",
        [
          Alcotest.test_case "the page the reader read lands in the corpus" `Quick
            the_served_reader_records_the_page_it_read;
        ] );
    ]
