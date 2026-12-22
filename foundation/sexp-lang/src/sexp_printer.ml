module V = Sexp_value

let add_string b buf s =
  Buffer.add_char buf '"';
  String.iter
    (fun c ->
      Sexp_budget.tick b;
      match c with
      | '"' -> Buffer.add_string buf "\\\""
      | '\\' -> Buffer.add_string buf "\\\\"
      | '\n' -> Buffer.add_string buf "\\n"
      | '\t' -> Buffer.add_string buf "\\t"
      | '\r' -> Buffer.add_string buf "\\r"
      | '\000' .. '\031' | '\127' -> Buffer.add_string buf (Printf.sprintf "\\u%04x" (Char.code c))
      | c -> Buffer.add_char buf c)
    s;
  Buffer.add_char buf '"'

let add_double buf x =
  if Float.is_nan x then Buffer.add_string buf "##NaN"
  else if x = Float.infinity then Buffer.add_string buf "##Inf"
  else if x = Float.neg_infinity then Buffer.add_string buf "##-Inf"
  else begin
    if Float.sign_bit x then Buffer.add_char buf '-';
    if x = 0.0 then Buffer.add_string buf "0.0"
    else begin
      let digits, e = Sexp_number.shortest_decimal x in
      let n = String.length digits in
      let from i = if i < n then String.sub digits i (n - i) else "0" in
      if e > 20 || e < -7 then begin
        Buffer.add_char buf digits.[0];
        Buffer.add_char buf '.';
        Buffer.add_string buf (from 1);
        Buffer.add_char buf 'e';
        Buffer.add_string buf (string_of_int e)
      end
      else if e < 0 then begin
        Buffer.add_string buf "0.";
        Buffer.add_string buf (String.make (-e - 1) '0');
        Buffer.add_string buf digits
      end
      else begin
        Buffer.add_string buf (String.sub digits 0 (Int.min n (e + 1)));
        if n < e + 1 then Buffer.add_string buf (String.make (e + 1 - n) '0');
        Buffer.add_char buf '.';
        Buffer.add_string buf (from (e + 1))
      end
    end
  end

let add_name buf { V.namespace; name } =
  Option.iter (fun ns -> Buffer.add_string buf ns; Buffer.add_char buf '/') namespace;
  Buffer.add_string buf name

let rec print b buf x =
  Sexp_budget.tick b;
  match x with
  | V.Nil -> Buffer.add_string buf "nil"
  | V.Bool x -> Buffer.add_string buf (if x then "true" else "false")
  | V.Number (Sexp_number.Integer n) -> Buffer.add_string buf (Sexp_number.Integer.to_decimal b n)
  | V.Number (Sexp_number.Ratio (n, d)) ->
    Buffer.add_string buf (Sexp_number.Integer.to_decimal b n);
    Buffer.add_char buf '/';
    Buffer.add_string buf (Sexp_number.Integer.to_decimal b d)
  | V.Number (Sexp_number.Double x) -> add_double buf x
  | V.String s -> add_string b buf s
  | V.Keyword name -> Buffer.add_char buf ':'; add_name buf name
  | V.Symbol (name, _) -> add_name buf name
  | V.List (l, _) -> group b buf "(" ")" (fun item -> List.iter item l)
  | V.Vector (v, _) -> group b buf "[" "]" (fun item -> V.Vector.fold b (fun () x -> item x) () v)
  | V.Map (m, _) -> group b buf "{" "}" (fun item -> V.Map.fold b (fun () k v -> item k; item v) () m)
  | V.Set (s, _) -> group b buf "#{" "}" (fun item -> V.Set.fold b (fun () x -> item x) () s)
  | V.Function f ->
    Buffer.add_string buf "#<fn";
    Option.iter (fun name -> Buffer.add_char buf ' '; Buffer.add_string buf name) (V.Function.name f);
    Buffer.add_char buf '>'
  | V.Error { V.category; message; _ } ->
    Buffer.add_string buf "#<error ";
    add_name buf category;
    Buffer.add_string buf ": ";
    Buffer.add_string buf message;
    Buffer.add_char buf '>'
  | V.Opaque o ->
    Buffer.add_string buf "#<";
    Buffer.add_string buf (V.Opaque.name (V.Opaque.kind_of o));
    (match V.Opaque.text o with
     | "" -> ()
     | text -> Buffer.add_char buf ' '; Buffer.add_string buf text);
    Buffer.add_char buf '>'

and group b buf opener closer each =
  Sexp_budget.enter b;
  Buffer.add_string buf opener;
  let first = ref true in
  (match
     each (fun x ->
       if !first then first := false else Buffer.add_char buf ' ';
       print b buf x)
   with
   | () -> Sexp_budget.leave b
   | exception e -> Sexp_budget.leave b; raise e);
  Buffer.add_string buf closer

let to_string b x =
  let buf = Buffer.create 64 in
  print b buf x;
  Buffer.contents buf

let document b values =
  let buf = Buffer.create 256 in
  List.iter (fun x -> print b buf x; Buffer.add_char buf '\n') values;
  Buffer.contents buf
