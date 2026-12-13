open Common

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
  let header r kind =
    require (bytes r 6 = "HBLD" ^ String.make 1 (Char.chr kind) ^ "\001") "wrong header"
  let finish r = require (remaining r = 0) "trailing bytes"
  let tag r max =
    let tag = u8 r in
    require (tag >= 1 && tag <= max) "unknown tag";
    tag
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

type target = {
  rule : Rule.t;
  name : string;
  visibility : int;
  toolchain : string;
  platform : string;
  edition : string;
  optimize : string;
  crate : string;
  flags : string list;
  root : string;
  srcs : (int * string) list;
  links : string list;
  outputs : string list;
}

let sorted key xs =
  let rec loop = function
    | a :: (b :: _ as rest) -> compare (key a) (key b) < 0 && loop rest
    | _ -> true
  in
  require (loop xs) "unordered or duplicate fields";
  xs

let output_name s = relative s && not (String.contains s '/')
let read_target r =
  let open Read in
  let rule = Rule.of_tag (tag r 4) in
  let target_name = str r in
  require (name target_name) "invalid target name";
  let visibility = tag r 2 in
  let toolchain = str r in
  let platform = str r in
  require (token toolchain && token platform) "invalid toolchain or platform";
  let edition = str r in
  let optimize = str r in
  let crate = str r in
  require (Rule.edition edition && Rule.optimize optimize && Rule.crate_name crate)
    "invalid Rust edition, optimization level or crate name";
  let flags = list r str in
  require (List.for_all Rule.flag flags &&
    List.length (List.sort_uniq String.compare flags) = List.length flags) "invalid flags";
  let root = str r in
  require (relative root) "invalid root path";
  let srcs = list r (fun r ->
      let tag = tag r 2 in
      let s = str r in
      require ((if tag = 1 then relative else pattern) s) "invalid source";
      tag, s) |> sorted Fun.id in
  let links = list r str |> sorted Fun.id in
  require (List.for_all (fun s ->
      Option.is_some (label s) || (String.starts_with ~prefix:":" s && name (String.sub s 1 (String.length s - 1)))) links)
    "invalid link";
  let binary =
    if rule = Rule.Binary then
      let o = str r in require (output_name o) "invalid output name"; Some o
    else None
  in
  let outputs = Rule.outputs rule ~crate ~binary in
  {rule; name = target_name; visibility; toolchain; platform; edition; optimize; crate;
   flags; root; srcs; links; outputs}

let declaration data =
  let open Read in
  let r = make data in
  header r 1;
  let project = str r in
  require (name project) "invalid project name";
  let targets = list r read_target |> sorted (fun t -> t.name) in
  finish r;
  project, targets

let bundle data =
  let open Read in
  let r = make data in
  header r 2;
  let packages = list r (fun r ->
      let path = str r in
      require (path = "" || (relative path && not (List.mem ".git" (components path)))) "invalid package path";
      let size = u32 r in
      path, bytes r size) |> sorted fst in
  finish r;
  packages

let encode_bundle packages =
  let open Write in
  let b = Buffer.create 512 in
  header b 2;
  list b (fun b (path, data) -> sized b path; sized b data) packages;
  Buffer.contents b

let blob_ref reference =
  require (String.length reference = 42 && reference.[0] = '\001' && reference.[9] = '\001')
    "invalid blob reference";
  reference

let ref_text reference =
  Printf.sprintf "blob,%Lu,b3:%s" (String.get_int64_le reference 1) (hex (String.sub reference 10 32))

let parse_ref s =
  match String.split_on_char ',' s with
  | ["blob"; size; digest] when decimal size && String.length digest = 67 && String.starts_with ~prefix:"b3:" digest ->
      let b = Buffer.create 42 in
      Write.u8 b 1;
      Buffer.add_int64_le b (Int64.of_string ("0u" ^ size));
      Write.u8 b 1;
      Write.bytes b (unhex (String.sub digest 3 64));
      Buffer.contents b
  | _ -> raise Exit

let write_file b (name, executable, reference) =
  Write.sized b name;
  Write.u8 b (Bool.to_int executable);
  Write.bytes b (blob_ref reference)

let entry ~digest key outputs =
  let b = Buffer.create 256 in
  Write.header b 4;
  Write.bytes b key;
  Write.list b write_file outputs;
  let bytes = Buffer.contents b in
  bytes ^ digest bytes

let entry_outputs ~digest key expected data =
  let open Read in
  let r = make data in
  header r 4;
  require (bytes r 32 = key) "wrong action key";
  let outputs = list r (fun r ->
      let name = str r in
      let executable = u8 r in
      require (output_name name && executable <= 1) "invalid output";
      let reference = blob_ref (bytes r 42) in
      name, executable = 1, reference) |> sorted (fun (n, _, _) -> n) in
  let prefix = String.sub data 0 r.pos in
  require (bytes r 32 = digest prefix) "wrong checksum";
  finish r;
  require (List.map (fun (n, _, _) -> n) outputs = expected) "wrong output names";
  outputs
