(* The capture, against a real grant.

   One JSON record per read, written behind an [Authority.Fs] grant — so the
   suite opens a real one over a temp directory (the same construction the
   factory's [build_capture] uses) and asks it three things: that a read lands
   and its record carries the page's payload back out, that two reads of
   different pages are two distinct entries, and that the entry ceiling drops
   the read it would push past. The clock is pinned, so the names the records
   take are deterministic: two reads of the same page on the same microsecond
   are the same file, not two, and three distinct pages are three. *)

module Fs = Mcp_caps.Authority.Fs
module Error = Mcp_caps.Error
module Policy = Mcp_caps.Policy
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
  {
    E.text = "the body text";
    title = Some title;
    E.total_chars = 13;
    path_addressable = false;
  }

let one_read_lands_and_carries_its_payload () =
  with_capture ~max_write_bytes:65_536 ~max_entries:8 (root ^ "/one") (fun cap grant ->
    Alcotest.(check bool) "the write reports success" true
      (Capture.record cap ~url:"https://example.test/a" ~content_type:Some "text/html" ~status:200
         ~body:"<html>the body text</html>" ~extracted:(sample "The Page") ~backend:"stdlib");
    let [ name ] = entries grant in
    Alcotest.(check bool) "the entry is a .json file" true (String.endswith name ".json");
    let fields =
      match Yojson.Safe.from_string (read grant name) with
      | `Assoc fields -> fields
      | _ -> Alcotest.failf "the record is not a JSON object"
    in
    let get key = List.assoc key fields in
    let string_of t =
      match t with
      | `String s -> s
      | _ -> Alcotest.failf "expected a string"
    in
    let int_of t =
      match t with
      | `Int i -> i
      | _ -> Alcotest.failf "expected an int"
    in
    Alcotest.(check string) "the url is the page the read named" "https://example.test/a"
      (string_of (get "url"));
    Alcotest.(check string) "the raw bytes round-trip" "<html>the body text</html>"
      (string_of (get "raw"));
    Alcotest.(check string) "the backend is the one that extracted" "stdlib"
      (string_of (get "backend"));
    Alcotest.(check int) "the status is the one the read reported" 200 (int_of (get "status"));
    let extracted =
      match get "extracted" with
      | `Assoc fields -> fields
      | _ -> Alcotest.failf "extracted is not an object"
    in
    Alcotest.(check string) "the full extraction's text" "the body text"
      (string_of (List.assoc "text" extracted));
    Alcotest.(check int) "the full extraction's total" 13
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
    Alcotest.(check bool) "a record that fits the ceiling lands" true
      (Capture.record cap ~url:"https://example.test/small" ~content_type:None ~status:200
         ~body:"s" ~extracted:(sample "Small") ~backend:"stdlib");
    Alcotest.(check bool) "a record over the ceiling is dropped" false
      (Capture.record cap ~url:"https://example.test/big" ~content_type:None ~status:200
         ~body:(String.make 4096 "a") ~extracted:(sample "Big") ~backend:"stdlib");
    Alcotest.(check int) "the directory holds the one record it kept" 1
      (List.length (entries grant)))

let () =
  Alcotest.run "seekwright/fetch/capture"
    [
      "records",
      [
        Alcotest.test_case "a read lands and its record carries the payload" `Quick
          one_read_lands_and_carries_its_payload;
        Alcotest.test_case "two reads of different pages are two entries" `Quick
          two_reads_of_different_pages_are_two_entries;
        Alcotest.test_case "the write ceiling drops the record it would not hold" `Quick
          the_write_ceiling_drops_the_record_that_would_not_hold;
      ];
    ]
