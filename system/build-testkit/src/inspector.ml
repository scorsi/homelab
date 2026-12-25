(* The inspector: it says what it sees in files, for an environment that has no tool to look at
   bytes, and judges nothing. *)

exception Failed of string * string

(* The whole file. The channel is read to its end and never asked its length, which for a
   directory means nothing. *)
let read path =
  try
    In_channel.with_open_bin path (fun channel ->
        let contents = Buffer.create 65536 and chunk = Bytes.create 65536 in
        let rec loop () =
          match In_channel.input channel chunk 0 (Bytes.length chunk) with
          | 0 -> Buffer.contents contents
          | count ->
              Buffer.add_subbytes contents chunk 0 count;
              loop ()
        in
        loop ())
  with Sys_error message ->
    (* The message of an open that fails starts with the path, that of a read does not. *)
    let prefix = path ^ ": " in
    let message =
      if String.starts_with ~prefix message then
        let start = String.length prefix in
        String.sub message start (String.length message - start)
      else message
    in
    raise (Failed (path, message))

let same first second =
  let a = read first in
  let b = read second in
  let shorter = min (String.length a) (String.length b) in
  let rec differs offset =
    if offset < shorter && a.[offset] = b.[offset] then differs (offset + 1) else offset
  in
  let offset = differs 0 in
  if offset = String.length a && offset = String.length b then print_endline "same"
  else Printf.printf "differ at %d\n" offset

let elf path =
  let file = read path in
  let refuse message = raise (Failed (path, message)) in
  let foreign () = refuse "not a 64-bit x86-64 ELF file" in
  let truncated () = refuse "truncated ELF structure" in
  (* Offsets and sizes are unsigned 64-bit fields. *)
  let region offset size =
    let length = Int64.of_int (String.length file) in
    if Int64.unsigned_compare offset length > 0
       || Int64.unsigned_compare size (Int64.sub length offset) > 0
    then truncated ();
    String.sub file (Int64.to_int offset) (Int64.to_int size)
  in
  if not (String.starts_with ~prefix:"\x7fELF\x02\x01\x01" file) then foreign ();
  let header = region 0L 64L in
  let half offset = String.get_uint16_le header offset in
  let version = String.get_int32_le header 20 in
  let program_offset = String.get_int64_le header 32
  and section_offset = String.get_int64_le header 40
  and program_size = half 54
  and program_count = half 56
  and section_size = half 58
  and section_count = half 60 in
  (* A table at offset zero is no table: the file header is there. *)
  if half 18 <> 62 || version <> 1l
     || program_offset = 0L || program_size <> 56 || program_count = 0
     || section_offset = 0L || section_size <> 64 || section_count = 0
  then foreign ();
  let entry table size index =
    (* A table that starts beyond the file is refused before the addition can wrap around. *)
    ignore (region table 0L);
    region (Int64.add table (Int64.of_int (index * size))) (Int64.of_int size)
  in
  let needed = ref 0 and interpreter = ref false and rpath = ref false and runpath = ref false in
  let dynamic segment =
    let length = String.length segment in
    if length mod 16 <> 0 then truncated ();
    let rec scan offset =
      if offset < length then
        match String.get_int64_le segment offset with
        | 0L -> ()
        | tag ->
            if tag = 1L then incr needed;
            if tag = 15L then rpath := true;
            if tag = 29L then runpath := true;
            scan (offset + 16)
    in
    scan 0
  in
  for index = 0 to program_count - 1 do
    let program = entry program_offset program_size index in
    let kind = String.get_int32_le program 0 in
    (* The other fields of an unused entry, PT_NULL, mean nothing. *)
    if kind <> 0l then begin
      let segment =
        region (String.get_int64_le program 8) (String.get_int64_le program 32)
      in
      match kind with
      | 3l -> interpreter := true
      | 2l -> dynamic segment
      | _ -> ()
    end
  done;
  let symbol_table = ref false in
  for index = 0 to section_count - 1 do
    let section = entry section_offset section_size index in
    let kind = String.get_int32_le section 4 in
    (* An inactive section, SHT_NULL, and one without bytes in the file, SHT_NOBITS, lead
       nowhere. *)
    if kind <> 0l && kind <> 8l then
      ignore (region (String.get_int64_le section 24) (String.get_int64_le section 32));
    if kind = 2l then symbol_table := true
  done;
  let presence found = if found then "present" else "absent" in
  Printf.printf
    "class ELF64 little-endian x86-64\n\
     dynamic-dependencies %d\n\
     interpreter %s\n\
     rpath %s\n\
     runpath %s\n\
     symbol-table %s\n"
    !needed (presence !interpreter) (presence !rpath) (presence !runpath) (presence !symbol_table)

let first_place needle contents =
  let length = String.length needle in
  let last = String.length contents - length in
  let rec matches offset index =
    index = length || (contents.[offset + index] = needle.[index] && matches offset (index + 1))
  in
  let rec search offset =
    if offset > last then None
    else if matches offset 0 then Some offset
    else search (offset + 1)
  in
  search 0

(* Nothing is written before every file has been read. *)
let find needles files =
  let places path =
    let contents = read path in
    List.filter_map
      (fun needle ->
        Option.map
          (Printf.sprintf "%s: %s at %d" path needle)
          (first_place needle contents))
      needles
  in
  List.iter print_endline (List.concat_map places files)

let usage () =
  prerr_string
    "inspector same FILE FILE\ninspector elf FILE\ninspector find NEEDLE... -- FILE...\n";
  exit 2

let rec split_needles needles = function
  | "--" :: files -> (List.rev needles, files)
  | needle :: rest -> split_needles (needle :: needles) rest
  | [] -> usage ()

let () =
  try
    match List.tl (Array.to_list Sys.argv) with
    | [ "same"; first; second ] -> same first second
    | [ "elf"; path ] -> elf path
    | "find" :: rest ->
        let needles, files = split_needles [] rest in
        if needles = [] || files = [] || List.mem "" needles then usage ();
        find needles files
    | _ -> usage ()
  with Failed (path, message) ->
    Printf.eprintf "inspector: %s: %s\n" path message;
    exit 1
