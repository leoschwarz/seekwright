(** Optional bearer-token authentication for the HTTP listener.

    The token is one operator-wide shared secret from [SEEKWRIGHT_API_KEY]. It is not an account
    system: there is no caller identity, no per-caller quota and no stored credential. *)

val constant_time_equal : string -> string -> bool
(** Equality whose running time depends on the longer input's length, not on where the two values
    first differ. An empty value is compared like any other. *)

val bearer_token : string -> string option
(** The credential of an [Authorization: Bearer <token>] header, with the scheme matched
    case-insensitively. [None] for any other shape. *)

val authorized : api_key:string option -> authorization:string option -> bool
(** [true] when authentication is disabled ([api_key = None]), or when the header carries the
    configured token. A missing, malformed or different credential is [false]. *)
