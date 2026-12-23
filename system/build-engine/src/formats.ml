exception Invalid of string
let require test message = if not test then raise (Invalid message)

module Read = struct
  (* [data] holds the bytes from [pos] to [stop]. [fill] gives those that follow, of which [left]
     says how many there are when it is known. No more is asked of it than what is to be decoded,
     and [ahead] bytes. *)
  type t = {
    fill : Bytes.t -> int -> int -> int;
    mutable data : Bytes.t;
    mutable pos : int;
    mutable stop : int;
    mutable left : int option;
    mutable ahead : int;
  }

  (* The bytes of a string are never written to: nothing is left to fill. *)
  let make data =
    { fill = (fun _ _ _ -> 0); data = Bytes.unsafe_of_string data; pos = 0; stop = String.length data;
      left = Some 0; ahead = 0 }
  let stream ~size fill = { fill; data = Bytes.empty; pos = 0; stop = 0; left = size; ahead = 0 }

  let chunk = 65536
  (* For an input that is read to its end. *)
  let read_ahead r = r.ahead <- chunk

  let held r = r.stop - r.pos
  let remaining r = match r.left with Some left -> held r + left | None -> max_int

  (* Holds [n] bytes, or all that are left. Memory grows with what was read, not with [n]. *)
  let rec fetch r n =
    let held = held r in
    if held < n && r.left <> Some 0 then begin
      let wanted = min chunk (n - held + r.ahead) in
      let wanted = match r.left with Some left -> min wanted left | None -> wanted in
      if r.stop + wanted > Bytes.length r.data then begin
        let room =
          if held + wanted <= Bytes.length r.data then r.data
          else Bytes.create (max (held + wanted) (max 4096 (2 * held))) in
        Bytes.blit r.data r.pos room 0 held;
        r.data <- room;
        r.pos <- 0;
        r.stop <- held
      end;
      match r.fill r.data r.stop wanted with
      | 0 -> r.left <- Some 0
      | got ->
          r.stop <- r.stop + got;
          r.left <- Option.map (fun left -> left - got) r.left;
          fetch r n
    end

  let starts_with r prefix =
    let n = String.length prefix in
    fetch r n;
    held r >= n && String.equal (Bytes.sub_string r.data r.pos n) prefix
  let bytes r n =
    require (n >= 0 && n <= remaining r) "truncated field";
    fetch r n;
    require (n <= held r) "truncated field";
    let s = Bytes.sub_string r.data r.pos n in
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
  let finish r = fetch r 1; require (held r = 0) "trailing bytes"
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

(* What an action and an artifact report state of a specification: everything but its runtime
   requirements, which only the report has, on its own. *)
let write_spec b (spec : Artifact.spec) =
  let open Write in
  sized b spec.name;
  (match spec.kind with
   | Executable -> u8 b 1 | Static_archive -> u8 b 2 | Log -> u8 b 3
   | Specific (owner, kind) -> u8 b 4; sized b owner; sized b kind);
  sized b spec.role;
  (match spec.abi with None -> u8 b 0 | Some abi -> u8 b 1; sized b abi);
  u8 b (Bool.to_int spec.executable)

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

(* Each target has its label, the name and the platform of the toolchain that built it, if any,
   and its exports in the order of their names. *)
let artifact_report ~consumer targets =
  let open Write in
  let requirement b = function
    | Artifact.Beside name -> u8 b 1; sized b name
    | Capability {name; path} -> u8 b 2; sized b name; sized b path in
  let artifact b artifact =
    let spec = Artifact.spec artifact in
    write_spec b spec;
    bytes b (Cas_ref.wire (Artifact.reference artifact));
    list b requirement spec.requirements in
  let target b (label, producer, artifacts) =
    sized b label;
    (match producer with
     | None -> u8 b 0
     | Some (toolchain, platform) -> u8 b 1; sized b toolchain; sized b platform);
    list b artifact artifacts in
  let b = Buffer.create 4096 in
  header b 7;
  sized b consumer;
  list b target targets;
  Buffer.contents b
