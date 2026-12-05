let constant_time_equal left right =
  let left_length = String.length left in
  let right_length = String.length right in
  let limit = max left_length right_length in
  let difference = ref (left_length lxor right_length) in
  for index = 0 to limit - 1 do
    let left_byte = if index < left_length then Char.code left.[index] else 0 in
    let right_byte = if index < right_length then Char.code right.[index] else 0 in
    difference := !difference lor (left_byte lxor right_byte)
  done;
  !difference = 0

let bearer_token header =
  let scheme = "bearer " in
  let scheme_length = String.length scheme in
  if
    String.length header > scheme_length
    && String.equal (String.lowercase_ascii (String.sub header 0 scheme_length)) scheme
  then Some (String.sub header scheme_length (String.length header - scheme_length))
  else None

let authorized ~api_key ~authorization =
  match api_key with
  | None -> true
  | Some expected -> (
      match authorization with
      | None -> false
      | Some header -> (
          match bearer_token header with
          | None -> false
          | Some token -> constant_time_equal token expected))
