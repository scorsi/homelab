exception Invalid of string
let require test message = if not test then raise (Invalid message)

module Read = struct
  type t = { data : string; mutable pos : int }
  let make data = { data; pos = 0 }
  let remaining r = String.length r.data - r.pos
  let bytes r n =
    require (n >= 0 && n <= remaining r) "truncated field";
    let s = String.sub r.data r.pos n in
    r.pos <- r.pos + n;
    s
  let u8 r = Char.code (bytes r 1).[0]
  let u32 r = Int32.to_int (String.get_int32_le (bytes r 4) 0) land 0xffffffff
  let str r =
    let n = u32 r in
    let value = bytes r n in
    require (String.is_valid_utf_8 value) "invalid UTF-8";
    value
  let list r read =
    let n = u32 r in
    require (n <= remaining r) "truncated list";
    List.init n (fun _ -> read r)
  (* Checks each key against the one before it: a list is refused at its first unordered or
     repeated element, not once it is built. *)
  let ascending () =
    let previous = ref None in
    fun key ->
      require (match !previous with Some before -> String.compare before key < 0 | None -> true)
        "unordered or duplicate fields";
      previous := Some key
  let header r kind =
    require (bytes r 6 = "HBLD" ^ String.make 1 (Char.chr kind) ^ "\001") "wrong header"
  let finish r = require (remaining r = 0) "trailing bytes"
end

module Write = struct
  let bytes = Buffer.add_string
  let u8 b i = Buffer.add_char b (Char.chr i)
  let u32 b i =
    require (i >= 0 && i <= 0xffffffff) "field exceeds u32";
    Buffer.add_int32_le b (Int32.of_int i)
  let sized b s = u32 b (String.length s); bytes b s
  let list b write xs = u32 b (List.length xs); List.iter (write b) xs
  let header b kind = bytes b "HBLD"; u8 b kind; u8 b 1
end

let sorted key xs =
  let rec loop = function
    | a :: (b :: _ as rest) -> compare (key a) (key b) < 0 && loop rest
    | _ -> true
  in
  require (loop xs) "unordered or duplicate fields";
  xs

let output_name = Lexical.leaf

let write_file b (name, executable, reference) =
  Write.sized b name;
  Write.u8 b (Bool.to_int executable);
  Write.bytes b (Cas_ref.wire reference)

let entry ~digest key outputs =
  let b = Buffer.create 256 in
  Write.header b 4;
  Write.bytes b (Action_key.wire key);
  Write.list b write_file outputs;
  let bytes = Buffer.contents b in
  bytes ^ Blake3_digest.wire (digest bytes)

let entry_outputs ~digest key expected data =
  let open Read in
  let r = make data in
  header r 4;
  require (bytes r Action_key.wire_size = Action_key.wire key) "wrong action key";
  let ascend = ascending () in
  let outputs = list r (fun r ->
      let name = str r in
      require (output_name name) "invalid output";
      ascend name;
      let executable = u8 r in
      require (executable <= 1) "invalid output";
      let reference =
        match Cas_ref.blob_of_wire (bytes r Cas_ref.wire_size) with
        | Some reference -> reference
        | None -> raise (Invalid "invalid blob reference")
      in
      name, executable = 1, reference) in
  let prefix = String.sub data 0 r.pos in
  require (bytes r Blake3_digest.wire_size = Blake3_digest.wire (digest prefix)) "wrong checksum";
  finish r;
  require (List.map (fun (n, _, _) -> n) outputs = expected) "wrong output names";
  outputs
