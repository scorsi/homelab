module V = Sexp_value

type profile = Code | Data
type error = { location : V.location; message : string }

exception Error of error

type t = {
  budget : Sexp_budget.t;
  profile : profile;
  name : string;
  text : string;
  mutable pos : int;
  mutable line : int;
  mutable column : int;
}

type item = Form of V.location * V.t | Close of V.location * char | End

let fail location fmt = Printf.ksprintf (fun message -> raise (Error { location; message })) fmt
let here st = { V.source = st.name; line = st.line; column = st.column }
let annotated location = { V.location = Some location; metadata = None; literal = None }
let symbol location name = V.Symbol ({ V.namespace = None; name }, annotated location)
let eof st = st.pos >= String.length st.text

(* The byte [k] bytes ahead; 0xFF, which valid UTF-8 never contains, at the end. *)
let look st k =
  let i = st.pos + k in
  if i < String.length st.text then st.text.[i] else '\xff'

(* Move over one scalar value. *)
let advance st =
  Sexp_budget.tick st.budget;
  let c = st.text.[st.pos] and n = String.length st.text in
  st.pos <- st.pos + 1;
  if c = '\n' then begin
    st.line <- st.line + 1;
    st.column <- 1
  end
  else begin
    st.column <- st.column + 1;
    while st.pos < n && Char.code st.text.[st.pos] land 0xC0 = 0x80 do
      st.pos <- st.pos + 1
    done
  end

let nested st f =
  Sexp_budget.enter st.budget;
  match f () with
  | r -> Sexp_budget.leave st.budget; r
  | exception e -> Sexp_budget.leave st.budget; raise e

let scalar s i = Uchar.to_int (Uchar.utf_decode_uchar (String.get_utf_8_uchar s i))
let code_point u = Printf.sprintf "U+%04X" u
let digit c = c >= '0' && c <= '9'
let letter c = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
let space c = c = ' ' || c = '\t' || c = '\n' || c = '\r' || c = '\011' || c = '\012' || c = ','
let ends_token c = space c || c = '\xff' || String.contains "()[]{}\";@^`~\\" c

(* One flag per byte, so that the scan of a token tests each byte once. *)
let table f = String.init 256 (fun i -> if f (Char.chr i) then '1' else '0')
let ending = table ends_token
let plain = table (fun c -> c >= ' ' && c < '\x7f' && not (ends_token c))

(* Control characters and Unicode whitespace, refused outside strings and comments. *)
let unsupported u =
  u < 0x20 || (u >= 0x7F && u <= 0xA0) || u = 0x1680 || (u >= 0x2000 && u <= 0x200A)
  || u = 0x2028 || u = 0x2029 || u = 0x202F || u = 0x205F || u = 0x3000

(* The token at the position; [loc] is where the refusal of a non-ASCII character goes. Of an
   unsupported character and another non-ASCII one, the first met decides. *)
let token st loc =
  let start = st.pos in
  while ending.[Char.code (look st 0)] = '0' do
    if plain.[Char.code (look st 0)] = '0' then begin
      let u = scalar st.text st.pos in
      if unsupported u then
        fail (here st) "unsupported character %s outside a string or comment" (code_point u);
      if u >= 0x80 then fail loc "symbols and keywords are ASCII only: %s" (code_point u)
    end;
    advance st
  done;
  String.sub st.text start (st.pos - start)

(* Numbers *)

let digits s = s <> "" && String.for_all digit s
let part s i j = String.sub s i (j - i)

type shape = Integer | Ratio of string * string | Decimal | Other

(* The shape of an unsigned literal. *)
let shape s =
  let n = String.length s in
  let whole s = digits s && (s = "0" || s.[0] <> '0') in
  if whole s then Integer
  else
    match String.index_opt s '/' with
    | Some i ->
      let num = part s 0 i and den = part s (i + 1) n in
      if whole num && whole den then Ratio (num, den) else Other
    | None ->
      let e = match String.index_opt s 'e' with None -> String.index_opt s 'E' | e -> e in
      let mantissa, exponent =
        match e with
        | None -> s, true
        | Some i ->
          let signed = i + 1 < n && (s.[i + 1] = '+' || s.[i + 1] = '-') in
          part s 0 i, digits (part s (if signed then i + 2 else i + 1) n) in
      let mantissa =
        match String.index_opt mantissa '.' with
        | None -> e <> None && whole mantissa
        | Some i -> whole (part mantissa 0 i) && digits (part mantissa (i + 1) (String.length mantissa))
      in
      if mantissa && exponent then Decimal else Other

let number st loc tok =
  let invalid reason = fail loc "invalid number: %s%s" tok reason in
  let signed = tok.[0] = '+' || tok.[0] = '-' in
  let body = if signed then part tok 1 (String.length tok) else tok in
  let n = String.length body in
  let integer s =
    match Sexp_number.Integer.of_decimal st.budget s with Some i -> i | None -> invalid "" in
  match shape body with
  | Integer -> Sexp_number.integer (integer tok)
  | Ratio (_, den) when den = "0" -> invalid ": a ratio cannot have a zero denominator"
  | Ratio (num, den) ->
    let num = if tok.[0] = '-' then "-" ^ num else num in
    Sexp_number.ratio st.budget (integer num) (integer den)
  | Decimal ->
    let x = Sexp_number.double_of_decimal tok in
    if Float.is_finite x then Sexp_number.double x
    else invalid ": out of the range of doubles; write ##Inf or ##-Inf"
  | Other ->
    let at i = if i < n then body.[i] else ' ' in
    let rec radix i = if digit (at i) then radix (i + 1) else i > 0 && (at i = 'r' || at i = 'R') in
    let rec slash_zero i =
      i < n && ((at i = '/' && at (i + 1) = '0' && digit (at (i + 2))) || slash_zero (i + 1)) in
    let rec lone_point i =
      i < n
      && ((at i = '.' && not (i > 0 && digit (at (i - 1)) && digit (at (i + 1)))) || lone_point (i + 1))
    in
    if at 0 = '0' && (at 1 = 'x' || at 1 = 'X') then invalid ": hexadecimal notation is not supported"
    else if radix 0 then invalid ": radix notation is not supported"
    else if
      (at (n - 1) = 'N' || at (n - 1) = 'M')
      && match shape (part body 0 (n - 1)) with
         | Other -> false
         | Ratio (_, den) -> den <> "0"
         | Integer | Decimal -> true
    then
      invalid
        ": integers are always exact and of any size; the N and M suffixes are not supported"
    else if lone_point 0 then
      invalid ": a decimal point needs digits on both sides"
    else if (at 0 = '0' && digit (at 1)) || slash_zero 0 then
      invalid ": leading zeros and octal notation are not supported"
    else invalid ""

(* Symbols and keywords *)

type verdict = Good | Bad | Interop

let name_chars = table (fun c -> letter c || digit c || String.contains "*+!-_'?<>=.&%$" c)
let name_char c = name_chars.[Char.code c] = '1'

let contains_dots s =
  let rec go i = i + 1 < String.length s && ((s.[i] = '.' && s.[i + 1] = '.') || go (i + 1)) in
  go 0

let verdict s =
  let n = String.length s in
  if n = 0 || not (String.for_all name_char s) then Bad
  else if digit s.[0] || s.[0] = '\'' then Bad
  else if n > 1 && (s.[0] = '+' || s.[0] = '-' || s.[0] = '.') && digit s.[1] then Bad
  else if s.[0] = '.' || s.[n - 1] = '.' || contains_dots s then Interop
  else Good


(* The namespace and name of a token, with the verdict on both. *)
let split ~division s =
  let n = String.length s in
  if division && s = "/" then None, s, Good
  else
    match String.index_opt s '/' with
    | None -> None, s, verdict s
    | Some i ->
      let ns = part s 0 i and name = part s (i + 1) n in
      let v = verdict ns in
      Some ns, name, if v <> Good || (division && name = "/") then v else verdict name

let argument tok =
  let n = String.length tok in
  tok = "%" || tok = "%&"
  || n <= 3 && tok.[1] <> '0' && digits (part tok 1 n) && int_of_string (part tok 1 n) <= 20

let atom st ~shorthand loc tok =
  let n = String.length tok in
  let at i = if i < n then tok.[i] else ' ' in
  let sign = at 0 = '+' || at 0 = '-' in
  if digit (at 0) || (at 0 = '.' && digit (at 1))
     || (sign && (digit (at 1) || (at 1 = '.' && digit (at 2))))
  then V.Number (number st loc tok)
  else begin
    if tok = "nil" then V.Nil
    else if tok = "true" then V.Bool true
    else if tok = "false" then V.Bool false
    else if at 0 = ':' && at 1 = ':' then fail loc "auto-resolved keywords (::) are not supported"
    else if at 0 = ':' then
      match split ~division:false (part tok 1 n) with
      | namespace, name, Good -> V.Keyword { V.namespace; name }
      | _ -> fail loc "invalid keyword: %s" tok
    else begin
      if shorthand && at 0 = '%' && (not (String.contains tok '/')) && not (argument tok) then
        fail loc "invalid function shorthand argument: %s" tok;
      (* [x#]: one final # on a symbol without namespace. *)
      let generated = n > 1 && at (n - 1) = '#' in
      match split ~division:true (if generated then part tok 0 (n - 1) else tok) with
      | None, name, Good when not (generated && name = "/") ->
        V.Symbol ({ V.namespace = None; name = tok }, annotated loc)
      | (Some _ as namespace), name, Good when not generated ->
        V.Symbol ({ V.namespace; name }, annotated loc)
      | _, _, Interop -> fail loc "invalid symbol: %s: host interop is not supported" tok
      | _ -> fail loc "invalid symbol: %s" tok
    end
  end

(* Strings *)

let string st loc =
  let unclosed () = fail loc "unexpected end of input: unclosed \" opened here" in
  let buf = Buffer.create 16 in
  let hex c =
    match c with
    | '0' .. '9' -> Some (Char.code c - 48)
    | 'a' .. 'f' -> Some (Char.code c - 87)
    | 'A' .. 'F' -> Some (Char.code c - 55)
    | _ -> None in
  let escape at =
    match look st 0 with
    | '"' | '\\' as c -> advance st; Buffer.add_char buf c
    | 'n' -> advance st; Buffer.add_char buf '\n'
    | 't' -> advance st; Buffer.add_char buf '\t'
    | 'r' -> advance st; Buffer.add_char buf '\r'
    | 'u' ->
      advance st;
      let u = ref 0 in
      for _ = 1 to 4 do
        match hex (look st 0) with
        | Some d -> advance st; u := (!u * 16) + d
        | None -> fail at "\\u needs four hexadecimal digits naming a Unicode scalar value"
      done;
      if not (Uchar.is_valid !u) then
        fail at "\\u needs four hexadecimal digits naming a Unicode scalar value";
      Buffer.add_utf_8_uchar buf (Uchar.of_int !u)
    | _ ->
      let start = st.pos in
      advance st;
      fail at "unsupported string escape \\%s" (part st.text start st.pos) in
  let rec go () =
    if eof st then unclosed ();
    match look st 0 with
    | '"' -> advance st
    | '\\' ->
      let at = here st in
      advance st;
      if eof st then unclosed ();
      escape at;
      go ()
    | c when (c < ' ' && c <> '\n' && c <> '\t' && c <> '\r') || c = '\x7f' ->
      fail (here st) "unescaped control character %s in a string" (code_point (Char.code c))
    | _ ->
      let start = st.pos in
      advance st;
      Buffer.add_substring buf st.text start (st.pos - start);
      go () in
  advance st;
  go ();
  Buffer.contents buf

(* Forms *)

let not_orderable at = fail at "not orderable: ##NaN cannot be a map key or set item"
let forms items = List.rev_map snd items

let map_of st loc items =
  let b = st.budget in
  let rec go m = function
    | (at, k) :: (_, v) :: rest ->
      let m' = try V.Map.add b k v m with V.Not_orderable _ -> not_orderable at in
      if V.Map.cardinal m' = V.Map.cardinal m then
        fail at "duplicate key in a map literal: %s" (Sexp_printer.to_string b k);
      go m' rest
    | _ -> m in
  if List.length items land 1 = 1 then fail loc "a map literal needs an even number of forms";
  let m = go V.Map.empty (List.rev items) in
  let literal = if st.profile = Code then Some (forms items) else None in
  V.Map (m, { (annotated loc) with V.literal })

let set_of st loc items =
  let b = st.budget in
  let rec go s = function
    | (at, x) :: rest ->
      let s' = try V.Set.add b x s with V.Not_orderable _ -> not_orderable at in
      if V.Set.cardinal s' = V.Set.cardinal s then
        fail at "duplicate item in a set literal: %s" (Sexp_printer.to_string b x);
      go s' rest
    | [] -> s in
  let s = go V.Set.empty (List.rev items) in
  let literal = if st.profile = Code then Some (forms items) else None in
  V.Set (s, { (annotated loc) with V.literal })

let code st loc notation =
  if st.profile = Data then fail loc "not a data value: %s" notation

(* [shorthand] is true inside [#( … )]. *)
let rec item st ~shorthand =
  blank st ~shorthand;
  let loc = here st in
  let prefix length notation head =
    code st loc head;
    for _ = 1 to length do advance st done;
    let x = operand st ~shorthand loc notation in
    Form (loc, V.List ([ symbol loc head; x ], annotated loc)) in
  match look st 0 with
  | '\xff' -> End
  | (')' | ']' | '}') as c -> advance st; Close (loc, c)
  | '(' ->
    advance st;
    Form (loc, V.List (forms (sequence st ~shorthand loc "(" ')'), annotated loc))
  | '[' ->
    advance st;
    let items = forms (sequence st ~shorthand loc "[" ']') in
    Form (loc, V.Vector (V.Vector.of_list st.budget items, annotated loc))
  | '{' ->
    advance st;
    Form (loc, map_of st loc (sequence st ~shorthand loc "{" '}'))
  | '"' -> Form (loc, V.String (string st loc))
  | '\'' -> prefix 1 "'" "quote"
  | '`' -> prefix 1 "`" "syntax-quote"
  | '~' when look st 1 = '@' -> prefix 2 "~@" "unquote-splicing"
  | '~' -> prefix 1 "~" "unquote"
  | '^' -> code st loc "metadata"; metadata st ~shorthand loc
  | '@' -> fail loc "deref (@) is not supported: there are no mutable references"
  | '\\' -> fail loc "character literals are not supported"
  | '#' -> dispatch st ~shorthand loc
  | _ ->
    let tok = token st loc in
    Form (loc, atom st ~shorthand loc tok)

(* Skip whitespace, comments and discarded forms. *)
and blank st ~shorthand =
  match look st 0 with
  | ';' ->
    while (not (eof st)) && look st 0 <> '\n' do advance st done;
    blank st ~shorthand
  | '#' when look st 1 = '_' ->
    let loc = here st in
    advance st;
    advance st;
    ignore (operand st ~shorthand loc "#_");
    blank st ~shorthand
  | c when space c -> advance st; blank st ~shorthand
  | _ -> ()

(* The form a prefix applies to. *)
and operand st ~shorthand loc notation =
  match nested st (fun () -> item st ~shorthand) with
  | Form (_, x) -> x
  | End -> fail loc "unexpected end of input after %s" notation
  | Close (at, c) -> fail at "unexpected %c" c

(* The items up to the closing delimiter, last first. *)
and sequence st ~shorthand loc opener closer =
  let rec go acc =
    match item st ~shorthand with
    | Form (at, x) -> go ((at, x) :: acc)
    | Close (_, c) when c = closer -> acc
    | Close (at, c) -> fail at "expected %c to close %s but found %c" closer opener c
    | End -> fail loc "unexpected end of input: unclosed %s opened here" opener in
  nested st (fun () -> go [])

(* Each [^] of a stack is one level inside the one before it. *)
and metadata st ~shorthand first =
  let b = st.budget in
  let rec go m =
    let loc = here st in
    advance st;
    blank st ~shorthand;
    if look st 0 = '^' then fail loc "invalid metadata: metadata is ^:keyword or ^{map}";
    let entries =
      match operand st ~shorthand loc "^" with
      | V.Keyword _ as k -> [ k, V.Bool true ]
      | V.Map (m, _) -> V.Map.bindings b m
      | V.Symbol _ | V.String _ ->
        fail loc "type hints are not supported; metadata is ^:keyword or ^{map}"
      | _ -> fail loc "invalid metadata: metadata is ^:keyword or ^{map}" in
    let add m (k, v) =
      let m' = V.Map.add b k v m in
      if V.Map.cardinal m' = V.Map.cardinal m then
        fail loc "duplicate metadata key: %s" (Sexp_printer.to_string b k);
      m' in
    let m = List.fold_left add m entries in
    blank st ~shorthand;
    if look st 0 = '^' then nested st (fun () -> go m)
    else
      match operand st ~shorthand loc "^" with
      | (V.Symbol _ | V.List _ | V.Vector _ | V.Map _ | V.Set _) as x ->
        let metadata = if V.Map.cardinal m = 0 then None else Some m in
        Form (first, V.annotate { (V.annotation x) with V.metadata } x)
      | _ -> fail first "metadata applies to a symbol or a collection" in
  go V.Map.empty

and dispatch st ~shorthand loc =
  let refuse message = fail loc "%s" message in
  match look st 1 with
  | '{' ->
    advance st;
    advance st;
    Form (loc, set_of st loc (sequence st ~shorthand loc "#{" '}'))
  | '(' ->
    code st loc "function shorthand";
    if shorthand then refuse "nested #( … ) is not supported";
    advance st;
    let inner = here st in
    advance st;
    let body = V.List (forms (sequence st ~shorthand:true inner "(" ')'), annotated inner) in
    Form (loc, V.List ([ symbol loc "fn-shorthand"; body ], annotated loc))
  | '#' ->
    advance st;
    advance st;
    let x =
      match token st loc with
      | "Inf" -> Float.infinity
      | "-Inf" -> Float.neg_infinity
      | "NaN" -> Float.nan
      | tok -> fail loc "unsupported symbolic value ##%s" tok in
    Form (loc, V.Number (Sexp_number.double x))
  | '"' -> refuse "regular expressions are not supported"
  | '\'' -> refuse "var quote (#') is not supported"
  | '?' -> refuse "reader conditionals are not supported"
  | ':' -> refuse "namespaced map literals are not supported"
  | '=' -> refuse "read-time evaluation (#=) is not supported"
  | '!' -> refuse "#! comments are not supported"
  | c when letter c ->
    advance st;
    let tok = token st loc in
    fail loc "tagged literals are not supported: #%s" tok
  | c when space c || c = '\xff' -> refuse "unsupported reader notation #"
  | _ ->
    advance st;
    let start = st.pos and u = scalar st.text st.pos in
    if unsupported u then
      fail (here st) "unsupported character %s outside a string or comment" (code_point u);
    advance st;
    let c = part st.text start st.pos in
    if u >= 0x80 then fail loc "symbols and keywords are ASCII only: %s" (code_point u);
    fail loc "unsupported reader notation #%s" c

let start budget profile ~source text =
  let n = String.length text in
  let rec check i line column =
    if i < n then begin
      Sexp_budget.tick budget;
      let d = String.get_utf_8_uchar text i in
      if not (Uchar.utf_decode_is_valid d) then
        fail { V.source; line; column } "the source is not valid UTF-8";
      if text.[i] = '\n' then check (i + 1) (line + 1) 1
      else check (i + Uchar.utf_decode_length d) line (column + 1)
    end in
  check 0 1 1;
  { budget; profile; name = source; text; pos = 0; line = 1; column = 1 }

let next st =
  match item st ~shorthand:false with
  | Form (loc, x) -> Some (loc, x)
  | End -> None
  | Close (at, c) -> fail at "unexpected %c" c

let all budget profile ~source text =
  let st = start budget profile ~source text in
  let rec go acc = match next st with None -> List.rev acc | Some x -> go (x :: acc) in
  go []
