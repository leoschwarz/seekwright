(* Emits the production text block for every corpus case. [output_of] sends
   [Yojson.Safe.pretty_to_string] of the response JSON, so a study percentage
   counted over any other bytes would describe a format the server never
   sends. Decoding through [Model.search_response_of_yojson] also makes the
   corpus prove it is a response the wire codec accepts. *)

let read_file path = In_channel.with_open_bin path In_channel.input_all

let emit outdir id json =
  let bytes = Yojson.Safe.pretty_to_string json in
  Out_channel.with_open_bin
    (Filename.concat outdir (id ^ ".txt"))
    (fun oc -> Out_channel.output_string oc bytes)

let () =
  if Array.length Sys.argv <> 3 then (
    prerr_endline "usage: emit_a0 <corpus.jsonl> <outdir>";
    exit 2);
  let corpus = read_file Sys.argv.(1) in
  let outdir = Sys.argv.(2) in
  let failures = ref 0 in
  let fail line msg =
    incr failures;
    Printf.eprintf "case at corpus line %d: %s\n" line msg
  in
  String.split_on_char '\n' corpus
  |> List.filter (fun line -> String.trim line <> "")
  |> List.iteri (fun i line ->
      match Yojson.Safe.from_string line with
      | exception Yojson.Json_error msg -> fail (i + 1) msg
      | `Assoc kvs -> (
          match (List.assoc_opt "id" kvs, List.assoc_opt "response" kvs) with
          | Some (`String id), Some response -> (
              match Seekwright.Model.search_response_of_yojson response with
              | Ok r -> emit outdir id (Seekwright.Model.search_response_to_yojson r)
              | Error msg -> fail (i + 1) (id ^ ": " ^ msg))
          | _ -> fail (i + 1) "needs string \"id\" and object \"response\"")
      | _ -> fail (i + 1) "line is not a JSON object");
  if !failures > 0 then exit 1
