type t = { line : string; device : string; root : string; point : string; filesystem : string }

(* The kernel writes a space, a tab, a line feed and a backslash as \OOO. *)
let unescape text =
  let length = String.length text in
  let buffer = Buffer.create length in
  let digit at = Char.code text.[at] - Char.code '0' in
  let octal at = at < length && digit at >= 0 && digit at <= 7 in
  let rec from at =
    if at < length then
      if text.[at] = '\\' && octal (at + 1) && octal (at + 2) && octal (at + 3) then begin
        Buffer.add_char buffer
          (Char.chr (((digit (at + 1) * 64) + (digit (at + 2) * 8) + digit (at + 3)) land 255));
        from (at + 4)
      end else begin
        Buffer.add_char buffer text.[at];
        from (at + 1)
      end
  in
  from 0;
  Buffer.contents buffer

let parse line =
  let malformed () = failwith (Printf.sprintf "/proc/self/mountinfo: malformed: %S" line) in
  let rec filesystem = function
    | "-" :: name :: _ -> name
    | _ :: rest -> filesystem rest
    | [] -> malformed ()
  in
  match String.split_on_char ' ' line with
  | _id :: _parent :: device :: root :: point :: _options :: rest ->
      { line; device; root = unescape root; point = unescape point; filesystem = filesystem rest }
  | _ -> malformed ()

let read () =
  In_channel.with_open_bin "/proc/self/mountinfo" In_channel.input_all

(* The file is given in parts, between which a mount may change: two equal readings are whole. *)
let all () =
  let rec agree previous remaining =
    let current = read () in
    if current = previous then current
    else if remaining = 0 then failwith "/proc/self/mountinfo never stopped changing"
    else agree current (remaining - 1)
  in
  agree (read ()) 48 |> String.split_on_char '\n' |> List.filter (( <> ) "") |> List.map parse

let lies_under directory path =
  directory = "/" || path = directory || String.starts_with ~prefix:(directory ^ "/") path

let under directory mounts =
  let directory = Unix.realpath directory in
  (* The mount that holds the directory: the deepest, and of one point the last mounted. *)
  let holder =
    List.fold_left (fun best mount ->
      if not (lies_under mount.point directory) then best
      else match best with
        | Some kept when String.length kept.point > String.length mount.point -> best
        | _ -> Some mount)
      None (all ())
  in
  let holder =
    match holder with Some mount -> mount | None -> failwith (directory ^ ": in no mount")
  in
  let join root rest = if root = "/" then rest else root ^ rest in
  let within =
    let skipped = if holder.point = "/" then 0 else String.length holder.point in
    match join holder.root (String.sub directory skipped (String.length directory - skipped)) with
    | "" -> "/"
    | path -> path
  in
  List.filter (fun mount ->
    lies_under directory mount.point
    || (mount.device = holder.device && lies_under within mount.root))
    mounts

let namespaces = List.filter (fun mount -> mount.filesystem = "nsfs")

type difference = { added : t list; removed : t list }

let difference ~before ~after =
  let without others = List.filter (fun mount ->
    not (List.exists (fun other -> other.line = mount.line) others)) in
  { added = without before after; removed = without after before }
