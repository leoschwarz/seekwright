(* Emits the production text block for every corpus case. [output_of] sends
   [Yojson.Safe.pretty_to_string] of the response JSON, so a study percentage
   counted over any other bytes would describe a format the server never
   sends. Decoding through [Model.search_response_of_yojson] also makes the
   corpus prove it is a response the wire codec accepts.

   The [--digest] mode writes one line per case -- id, byte count, digest --
   instead of files, so a gate target can hold the A0 bytes of the committed
   corpus to a frozen pin without committing the payloads themselves. *)

let read_file path = In_channel.with_open_bin path In_channel.input_all

let emit outdir id json =
  let bytes = Yojson.Safe.pretty_to_string json in
  Out_channel.with_open_bin
    (Filename.concat outdir (id ^ ".txt"))
    (fun oc -> Out_channel.output_string oc bytes)

let usage digest_mode =
  prerr_endline
    (if digest_mode then "usage: emit_a0 --digest <case file>..."
     else "usage: emit_a0 <corpus.jsonl> <outdir>");
  exit 2

let () =
  let digest_mode = Array.length Sys.argv > 1 && Sys.argv.(1) = "--digest" in
  let inputs, outdir =
    if digest_mode then
      if Array.length Sys.argv < 3 then usage true
      else (Array.to_list (Array.sub Sys.argv 2 (Array.length Sys.argv - 2)), "")
    else if Array.length Sys.argv = 3 then ([ Sys.argv.(1) ], Sys.argv.(2))
    else usage false
  in
  let failures = ref 0 in
  let fail source line msg =
    incr failures;
    Printf.eprintf "%s line %d: %s\n" source line msg
  in
  let digests = ref [] in
  List.iter
    (fun path ->
      String.split_on_char '\n' (read_file path)
      |> List.filter (fun line -> String.trim line <> "")
      |> List.iteri (fun i line ->
          match Yojson.Safe.from_string line with
          | exception Yojson.Json_error msg -> fail path (i + 1) msg
          | `Assoc kvs -> (
              match (List.assoc_opt "id" kvs, List.assoc_opt "response" kvs) with
              | Some (`String id), Some response -> (
                  match Seekwright.Model.search_response_of_yojson response with
                  | Ok r ->
                      let json = Seekwright.Model.search_response_to_yojson r in
                      if digest_mode then
                        let bytes = Yojson.Safe.pretty_to_string json in
                        digests :=
                          (id, String.length bytes, Digest.to_hex (Digest.string bytes)) :: !digests
                      else emit outdir id json
                  | Error msg -> fail path (i + 1) (id ^ ": " ^ msg))
              | _ -> fail path (i + 1) "needs string \"id\" and object \"response\"")
          | _ -> fail path (i + 1) "line is not a JSON object"))
    inputs;
  if digest_mode then
    List.sort (fun (a, _, _) (b, _, _) -> String.compare a b) !digests
    |> List.iter (fun (id, length, hex) -> Printf.printf "%s %d %s\n" id length hex);
  if !failures > 0 then exit 1
