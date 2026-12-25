(* The bytes that the verbs write: the fields of package-manager/docs/formats.md, and the
   envelopes and references of content-addressed-store/docs/canonical.md. Values are packed as
   they are given, also those that a decoder refuses. *)

let add add_value value =
  let buffer = Buffer.create 8 in
  add_value buffer value;
  Buffer.contents buffer

let u8 = add Buffer.add_uint8
let u16 = add Buffer.add_uint16_le
let u32 number = add Buffer.add_int32_le (Int32.of_int number)
let u64 = add Buffer.add_int64_le
let str bytes = u32 (String.length bytes) ^ bytes
let list items = u32 (List.length items) ^ String.concat "" items

(* References. *)

type kind = Blob | Tree | Node

type reference = {
  kind : kind;
  size : int64;  (* unsigned *)
  digest : string;  (* 64 lowercase hexadecimal digits *)
}

let kind_tag = function Blob -> 1 | Tree -> 2 | Node -> 3
let kind_name = function Blob -> "blob" | Tree -> "tree" | Node -> "node"
let blake3 = 1

let hex bytes =
  let digits = "0123456789abcdef" in
  String.init (2 * String.length bytes) (fun i ->
      let byte = Char.code bytes.[i / 2] in
      digits.[if i mod 2 = 0 then byte lsr 4 else byte land 15])

let is_digest text =
  String.length text = 64
  && String.for_all (function '0' .. '9' | 'a' .. 'f' -> true | _ -> false) text

let reference_text { kind; size; digest } =
  Printf.sprintf "%s,%Lu,b3:%s" (kind_name kind) size digest

(* A size has one text form: no sign, no leading zero, at most 64 bits. *)
let size_of_text text =
  let decimal = text <> "" && String.for_all (function '0' .. '9' -> true | _ -> false) text in
  match if decimal then Int64.of_string_opt ("0u" ^ text) else None with
  | Some size when Printf.sprintf "%Lu" size = text -> Some size
  | _ -> None

let reference_of_text text =
  let kind_of = function
    | "blob" -> Some Blob
    | "tree" -> Some Tree
    | "node" -> Some Node
    | _ -> None
  in
  match String.split_on_char ',' text with
  | [ kind; size; id ] when String.starts_with ~prefix:"b3:" id -> (
      let digest = String.sub id 3 (String.length id - 3) in
      match (kind_of kind, size_of_text size) with
      | Some kind, Some size when is_digest digest -> Some { kind; size; digest }
      | _ -> None)
  | _ -> None

let reference { kind; size; digest } =
  let raw =
    String.init 32 (fun i -> Char.chr (int_of_string ("0x" ^ String.sub digest (2 * i) 2)))
  in
  u8 (kind_tag kind) ^ u64 size ^ u8 blake3 ^ raw

(* Envelopes. *)

type content = File of reference | Executable of reference | Directory of reference | Link of string

let entry (name, content) =
  u8 (String.length name) ^ name
  ^
  match content with
  | File blob -> u8 0 ^ reference blob
  | Executable blob -> u8 1 ^ reference blob
  | Directory tree -> u8 2 ^ reference tree
  | Link target -> u8 3 ^ u16 (String.length target) ^ target

let envelope kind = "HCAS" ^ u8 (kind_tag kind) ^ u8 1
let tree entries = envelope Tree ^ list (List.map entry entries)
let node references payload = envelope Node ^ list (List.map reference references) ^ str payload

(* Payloads. *)

type requirement =
  | Beside of string
  | Capability of string * string  (* its name, its path *)
  | Tagged of int * string  (* a tag that the format does not define, then a name *)

type package = {
  name : string;
  origin : int;
  platform : string;
  requires : string list;
  commands : string list;
  artifacts : (string * requirement list) list;
}

type candidate = { platform : string; revision : string; packages : string list }

let requirement = function
  | Beside name -> u8 1 ^ str name
  | Capability (name, path) -> u8 2 ^ str name ^ str path
  | Tagged (tag, name) -> u8 tag ^ str name

let requirements items = list (List.map requirement items)
let labels names = list (List.map str names)
let header ~kind ~version = "HPKG" ^ u8 kind ^ u8 version

(* The payload of a package in three pieces: what precedes its commands, its commands, its
   artifacts. *)
let package_pieces ~version (package : package) =
  ( header ~kind:1 ~version ^ str package.name ^ u8 package.origin ^ str package.platform
    ^ labels package.requires,
    labels package.commands,
    list (List.map (fun (path, needs) -> str path ^ requirements needs) package.artifacts) )

let candidate_payload { platform; revision; packages } =
  header ~kind:2 ~version:1 ^ str platform ^ str revision ^ labels packages
