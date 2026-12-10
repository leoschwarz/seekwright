(** Model-facing prose: tool descriptions and agent mode system prompt. *)

val search_description : string
val fetch_description : string

val answer_description : string
(** Tool descriptions. *)

val answer_system_prompt : string
(** Agent mode system prompt. *)
