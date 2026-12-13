open Budget

(* Exact integers use signed, little-endian base-10^9 limbs. One product plus
   carry and an existing limb still fits in an OCaml int on this target. *)
module Integer = struct
  let base = 1_000_000_000
  type t = { sign : int; digits : int array }
  let zero = {sign = 0; digits = [||]}
  let one = {sign = 1; digits = [|1|]}
  let trim sign digits =
    let length = ref (Array.length digits) in
    while !length > 0 && digits.(!length - 1) = 0 do decr length done;
    if !length = 0 then zero else
      {sign; digits = if !length = Array.length digits then digits else Array.sub digits 0 !length}
  let negate x = {x with sign = -x.sign}
  let abs x = {x with sign = abs x.sign}
  let compare_abs x y =
    let n = Array.length x.digits and m = Array.length y.digits in
    let rec compare_at i =
      if i < 0 then 0 else
        let c = Int.compare x.digits.(i) y.digits.(i) in
        if c <> 0 then c else compare_at (i - 1)
    in
    if n = m then compare_at (n - 1) else Int.compare n m
  let compare x y =
    if x.sign <> y.sign then Int.compare x.sign y.sign else x.sign * compare_abs x y
  let digit x i = if i < Array.length x.digits then x.digits.(i) else 0
  let add_abs budget x y =
    let carry = ref 0 in
    Array.init (1 + max (Array.length x.digits) (Array.length y.digits)) (fun i ->
        tick budget;
        let n = digit x i + digit y i + !carry in
        carry := n / base;
        n mod base)
  let sub_abs budget x y =
    let borrow = ref 0 in
    Array.init (Array.length x.digits) (fun i ->
        tick budget;
        let n = x.digits.(i) - digit y i - !borrow in
        borrow := if n < 0 then 1 else 0;
        n + !borrow * base)
  let add budget x y =
    if x.sign = 0 then y else if y.sign = 0 then x else
    if x.sign = y.sign then trim x.sign (add_abs budget x y)
    else if compare_abs x y >= 0 then trim x.sign (sub_abs budget x y)
    else trim y.sign (sub_abs budget y x)
  let mul_limb budget x limb =
    let carry = ref 0 in
    trim 1 (Array.init (Array.length x.digits + 1) (fun i ->
        tick budget;
        let n = digit x i * limb + !carry in
        carry := n / base;
        n mod base))
  let mul budget x y =
    if x.sign = 0 || y.sign = 0 then zero else
    let digits = Array.make (Array.length x.digits + Array.length y.digits) 0 in
    Array.iteri (fun i u ->
        let carry = ref 0 in
        Array.iteri (fun j v ->
            tick budget;
            let n = u * v + digits.(i+j) + !carry in
            digits.(i+j) <- n mod base;
            carry := n / base) y.digits;
        digits.(i + Array.length y.digits) <- !carry) x.digits;
    trim (x.sign * y.sign) digits
  let divmod budget x y =
    let remainder = ref zero in
    let quotient = Array.make (Array.length x.digits) 0 in
    for i = Array.length quotient - 1 downto 0 do
      let r = !remainder in
      let next = trim 1 (Array.init (1 + Array.length r.digits)
          (function 0 -> x.digits.(i) | n -> r.digits.(n - 1))) in
      let rec search lo hi =
        tick budget;
        if lo = hi then lo else
          let mid = (lo + hi + 1) / 2 in
          if compare_abs (mul_limb budget y mid) next <= 0 then search mid hi
          else search lo (mid - 1)
      in
      let digit = search 0 (base - 1) in
      quotient.(i) <- digit;
      remainder := trim 1 (sub_abs budget next (mul_limb budget y digit))
    done;
    trim (x.sign * y.sign) quotient, !remainder
  let rec gcd budget a b =
    if b.sign = 0 then a else gcd budget b (snd (divmod budget a b))
  let of_decimal budget s =
    let start, sign = if s.[0] = '-' then 1, -1 else if s.[0] = '+' then 1, 1 else 0, 1 in
    let n = String.length s - start in
    if n = 0 then raise Exit;
    trim sign (Array.init ((n + 8) / 9) (fun i ->
        tick budget;
        let stop = String.length s - i * 9 in
        let first = max start (stop - 9) in
        int_of_string (String.sub s first (stop - first))))
  let text budget x =
    if x.sign = 0 then "0" else
    let b = Buffer.create 24 in
    if x.sign < 0 then Buffer.add_char b '-';
    let i = Array.length x.digits - 1 in
    Buffer.add_string b (string_of_int x.digits.(i));
    for j = i - 1 downto 0 do
      tick budget;
      Printf.bprintf b "%09d" x.digits.(j)
    done;
    Buffer.contents b

  let radix_text budget radix x =
    if radix = 10 || x.sign = 0 then text budget x else
    let b = Buffer.create 24 in
    let rec emit x =
      if x.sign <> 0 then begin
        let carry = ref 0 in
        let d = Array.copy x.digits in
        for i = Array.length d - 1 downto 0 do
          tick budget;
          let n = !carry * base + d.(i) in
          d.(i) <- n / radix;
          carry := n mod radix
        done;
        Buffer.add_char b "0123456789abcdef".[!carry];
        emit (trim 1 d)
      end
    in
    emit (abs x);
    if x.sign < 0 then Buffer.add_char b '-';
    String.init (Buffer.length b) (fun i -> Buffer.nth b (Buffer.length b - 1 - i))
end

type t = Exact of Integer.t * Integer.t | Real of float

let integer x = Exact (x, Integer.one)
let zero = integer Integer.zero
let one = integer Integer.one
let fraction budget n d =
  if d.Integer.sign = 0 then syntax "zero denominator";
  if d = Integer.one then integer n else
  let g = Integer.gcd budget (Integer.abs n) (Integer.abs d) in
  let n = fst (Integer.divmod budget n g) and d = fst (Integer.divmod budget d g) in
  if d.sign < 0 then Exact (Integer.negate n, Integer.negate d) else Exact (n, d)

let float budget = function
  | Real x -> x
  | Exact (n, d) ->
      float_of_string (Integer.text budget n) /. float_of_string (Integer.text budget d)

let negate = function Real x -> Real (-.x) | Exact (n, d) -> Exact (Integer.negate n, d)
let add budget a b =
  let open Integer in
  match a, b with
  | Exact (x, u), Exact (y, v) when u = v ->
      if u = one then integer (add budget x y) else fraction budget (add budget x y) u
  | Exact (x, u), Exact (y, v) ->
      fraction budget (add budget (mul budget x v) (mul budget y u)) (mul budget u v)
  | _ -> Real (float budget a +. float budget b)
let mul budget a b =
  match a, b with
  | Exact (x, u), Exact (y, v) -> fraction budget (Integer.mul budget x y) (Integer.mul budget u v)
  | _ -> Real (float budget a *. float budget b)
let compare budget a b =
  let exact_compare x u y v =
    if u = v then Integer.compare x y
    else Integer.compare (Integer.mul budget x v) (Integer.mul budget y u)
  in
  let finite_components x =
    let bits = Int64.bits_of_float x in
    let exponent = Int64.to_int (Int64.logand 2047L (Int64.shift_right_logical bits 52)) in
    let mantissa = Int64.to_int (Int64.logand bits 0xfffffffffffffL) in
    let n = (if exponent = 0 then mantissa else mantissa + (1 lsl 52)) in
    let n = Integer.of_decimal budget (string_of_int (if bits < 0L then -n else n)) in
    let rec power2 n =
      if n = 0 then Integer.one else
        let half = power2 (n / 2) in
        Integer.mul_limb budget (Integer.mul budget half half) (1 lsl (n mod 2))
    in
    let e = max 1 exponent - 1075 in
    if e >= 0 then Integer.mul budget n (power2 e), Integer.one else n, power2 (-e)
  in
  match a, b with
  | Exact (x, u), Exact (y, v) ->
      Some (exact_compare x u y v)
  | Real x, Real y ->
      if Float.is_nan x || Float.is_nan y then None else Some (Float.compare x y)
  | Exact (x, u), Real y | Real y, Exact (x, u) ->
      if Float.is_nan y then None else
      let direction = match a with Exact _ -> 1 | Real _ -> -1 in
      let cmp =
        if y = infinity then -1 else if y = neg_infinity then 1 else
          let y, v = finite_components y in exact_compare x u y v
      in Some (direction * cmp)

let text budget radix = function
  | Exact (n, d) when d = Integer.one -> Integer.radix_text budget radix n
  | Exact (n, d) ->
      Integer.radix_text budget radix n ^ "/" ^ Integer.radix_text budget radix d
  | Real _ when radix <> 10 -> runtime "number->string: inexact numbers require radix 10"
  | Real x ->
      if Float.is_nan x then "+nan.0"
      else if x = infinity then "+inf.0" else if x = neg_infinity then "-inf.0"
      else begin
        let rec shortest precision =
          let s = Printf.sprintf "%.*e" (precision - 1) x in
          if precision = 17 || float_of_string s = x then s else shortest (precision + 1)
        in
        match String.split_on_char 'e' (shortest 1) with
        | [m; e] ->
            let e = int_of_string e in
            let sign, m = if m.[0] = '-' then "-", String.sub m 1 (String.length m - 1) else "", m in
            let digits = String.concat "" (String.split_on_char '.' m) in
            let n = String.length digits in
            if e < -4 || (e >= 14 && e >= n + 3) then sign ^ m ^ "e" ^ Printf.sprintf "%+d" e
            else sign ^ (if e < 0 then "0." ^ String.make (-e - 1) '0' ^ digits
                         else if e + 1 >= n then digits ^ String.make (e + 1 - n) '0' ^ ".0"
                         else String.sub digits 0 (e + 1) ^ "." ^ String.sub digits (e + 1) (n - e - 1))
        | _ -> assert false
      end

let parse budget s =
  let n = String.length s in
  let start = if n > 0 && (s.[0] = '+' || s.[0] = '-') then 1 else 0 in
  let rec digits i =
    if i < n && s.[i] >= '0' && s.[i] <= '9' then (tick budget; digits (i + 1)) else i
  in
  let stop = digits start in
  let exact str = Integer.of_decimal budget str in
  if stop = n && stop > start then Some (integer (exact s))
  else if stop > start && stop < n && s.[stop] = '/' && stop + 1 < n && digits (stop + 1) = n then
    Some (fraction budget (exact (String.sub s 0 stop)) (exact (String.sub s (stop + 1) (n - stop - 1))))
  else
    let after_dot = if stop < n && s.[stop] = '.' then digits (stop + 1) else stop in
    let after_exp =
      if after_dot < n && (s.[after_dot] = 'e' || s.[after_dot] = 'E') then
        let i = after_dot + 1 in
        let i = if i < n && (s.[i] = '+' || s.[i] = '-') then i + 1 else i in
        let next = digits i in
        if next > i then next else after_dot
      else after_dot
    in
    if after_exp = n && (stop > start || after_dot > stop + 1) then Some (Real (float_of_string s))
    else None
