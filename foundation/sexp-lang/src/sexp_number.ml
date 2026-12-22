(* Magnitudes are little-endian arrays of base-2^30 limbs without a leading zero
   limb; zero is the empty array. A product of two limbs plus two limbs fits an
   OCaml int on a 64-bit target, the only kind supported. The budget is optional
   here because the decimal conversions of doubles take none: their operands
   are bounded by the format of a double, not by the input. *)
let () = assert (Sys.int_size >= 63)

module Nat = struct
  let bits = 30
  let base = 1 lsl bits
  let mask = base - 1
  let one = [|1|]
  let tick = function Some b -> Sexp_budget.tick b | None -> ()
  let make budget n =
    (match budget with
     | Some b when n > 32 -> Sexp_budget.reserve b (8. *. float n)
     | _ -> ());
    Array.make n 0
  let trim budget a =
    let n = ref (Array.length a) in
    while !n > 0 && a.(!n - 1) = 0 do tick budget; decr n done;
    if !n = Array.length a then a else Array.sub a 0 !n
  let rec width x = if x = 0 then 0 else 1 + width (x lsr 1)
  let bit_length a =
    let n = Array.length a in
    if n = 0 then 0 else (n - 1) * bits + width a.(n - 1)
  (* A value below 2^62. *)
  let of_small v =
    if v = 0 then [||] else if v < base then [|v|]
    else if v lsr bits < base then [|v land mask; v lsr bits|]
    else [|v land mask; (v lsr bits) land mask; v lsr (2 * bits)|]
  let compare budget a b =
    let n = Array.length a and m = Array.length b in
    let rec at i =
      if i < 0 then 0 else begin
        tick budget;
        let c = Int.compare a.(i) b.(i) in
        if c <> 0 then c else at (i - 1)
      end
    in
    if n <> m then Int.compare n m else at (n - 1)
  let add budget a b =
    let a, b = if Array.length a >= Array.length b then a, b else b, a in
    let n = Array.length a and m = Array.length b in
    let r = make budget (n + 1) and carry = ref 0 in
    for i = 0 to n - 1 do
      tick budget;
      let s = a.(i) + (if i < m then b.(i) else 0) + !carry in
      r.(i) <- s land mask;
      carry := s lsr bits
    done;
    r.(n) <- !carry;
    trim budget r
  (* Requires [a >= b]. *)
  let sub budget a b =
    let n = Array.length a and m = Array.length b in
    let r = make budget n and borrow = ref 0 in
    for i = 0 to n - 1 do
      tick budget;
      let d = a.(i) - (if i < m then b.(i) else 0) - !borrow in
      r.(i) <- d land mask;
      borrow := if d < 0 then 1 else 0
    done;
    trim budget r
  let mul budget a b =
    let n = Array.length a and m = Array.length b in
    if n = 0 || m = 0 then [||] else begin
      let r = make budget (n + m) in
      for i = 0 to n - 1 do
        let u = a.(i) and carry = ref 0 in
        for j = 0 to m - 1 do
          tick budget;
          let p = u * b.(j) + r.(i + j) + !carry in
          r.(i + j) <- p land mask;
          carry := p lsr bits
        done;
        r.(i + m) <- !carry
      done;
      trim budget r
    end
  let shift_left budget a s =
    let n = Array.length a and limbs = s / bits and s = s mod bits in
    if n = 0 then a else begin
      let r = make budget (n + limbs + 1) in
      for i = 0 to n - 1 do
        tick budget;
        let v = a.(i) lsl s in
        r.(i + limbs) <- r.(i + limbs) lor (v land mask);
        r.(i + limbs + 1) <- v lsr bits
      done;
      trim budget r
    end
  let shift_right budget a s =
    let n = Array.length a and limbs = s / bits and s = s mod bits in
    if limbs >= n then [||] else begin
      let r = make budget (n - limbs) in
      for i = 0 to n - limbs - 1 do
        tick budget;
        let high = if i + limbs + 1 < n then (a.(i + limbs + 1) lsl (bits - s)) land mask else 0 in
        r.(i) <- (a.(i + limbs) lsr s) lor high
      done;
      trim budget r
    end
  (* Whether one of the [s] lowest bits is set. *)
  let low_bits_set budget a s =
    let n = Array.length a and limbs = s / bits in
    let rec at i =
      if i >= n then false
      else if i = limbs then a.(i) land ((1 lsl (s mod bits)) - 1) <> 0
      else (tick budget; a.(i) <> 0 || at (i + 1))
    in
    at 0
  let test_bit a i =
    let limb = i / bits in
    limb < Array.length a && (a.(limb) lsr (i mod bits)) land 1 = 1
  (* [a] shifted right by [s], for a result known to fit an int. *)
  let bits_from a s =
    let first = s / bits and s = s mod bits and r = ref 0 in
    for i = first to Array.length a - 1 do
      let shift = (i - first) * bits - s in
      r := !r lor (if shift >= 0 then a.(i) lsl shift else a.(i) lsr (- shift))
    done;
    !r
  (* Requires [0 < d < base]. *)
  let divmod_small budget a d =
    let n = Array.length a in
    let q = make budget n and r = ref 0 in
    for i = n - 1 downto 0 do
      tick budget;
      let u = (!r lsl bits) lor a.(i) in
      q.(i) <- u / d;
      r := u mod d
    done;
    trim budget q, !r
  (* Knuth, The Art of Computer Programming, volume 2, 4.3.1, algorithm D. *)
  let divmod budget a b =
    let n = Array.length a and m = Array.length b in
    if m = 0 then raise Division_by_zero
    else if compare budget a b < 0 then [||], a
    else if m = 1 then
      let q, r = divmod_small budget a b.(0) in
      q, of_small r
    else begin
      let s = bits - width b.(m - 1) in
      let v = shift_left budget b s and shifted = shift_left budget a s in
      let u = make budget (n + 1) and q = make budget (n - m + 1) in
      Array.blit shifted 0 u 0 (Array.length shifted);
      let top = v.(m - 1) and next = v.(m - 2) in
      for j = n - m downto 0 do
        tick budget;
        let head = (u.(j + m) lsl bits) lor u.(j + m - 1) in
        let qhat = ref (head / top) and rhat = ref (head mod top) in
        while !rhat < base && (!qhat >= base || !qhat * next > (!rhat lsl bits) lor u.(j + m - 2)) do
          decr qhat;
          rhat := !rhat + top
        done;
        let carry = ref 0 and borrow = ref 0 in
        for i = 0 to m - 1 do
          tick budget;
          let p = !qhat * v.(i) + !carry in
          carry := p lsr bits;
          let d = u.(i + j) - (p land mask) - !borrow in
          u.(i + j) <- d land mask;
          borrow := if d < 0 then 1 else 0
        done;
        let d = u.(j + m) - !carry - !borrow in
        u.(j + m) <- d land mask;
        if d < 0 then begin
          (* The estimate was one too large: add the divisor back. *)
          decr qhat;
          carry := 0;
          for i = 0 to m - 1 do
            tick budget;
            let s = u.(i + j) + v.(i) + !carry in
            u.(i + j) <- s land mask;
            carry := s lsr bits
          done;
          u.(j + m) <- (u.(j + m) + !carry) land mask
        end;
        q.(j) <- !qhat
      done;
      trim budget q, shift_right budget (trim budget (Array.sub u 0 m)) s
    end
  let rec gcd budget a b =
    if Array.length b = 0 then a else (tick budget; gcd budget b (snd (divmod budget a b)))
  let rec pow budget a k =
    if k = 0 then one else if k = 1 then a else
      let half = pow budget (mul budget a a) (k / 2) in
      if k land 1 = 1 then mul budget a half else half
  let chunk = 1_000_000_000
  (* Reads the decimal digits of [s] from [start]: 10^9 is below the base, so
     nine digits never add more than one limb. *)
  let of_digits budget s start =
    let count = String.length s - start in
    let r = make budget (count / 9 + 1) and used = ref 0 and position = ref start in
    let first = count mod 9 in
    for k = 0 to (count - first) / 9 - (if first = 0 then 1 else 0) do
      tick budget;
      let width = if k = 0 && first <> 0 then first else 9 in
      let carry = ref (int_of_string (String.sub s !position width)) in
      position := !position + width;
      for i = 0 to !used - 1 do
        tick budget;
        let p = r.(i) * chunk + !carry in
        r.(i) <- p land mask;
        carry := p lsr bits
      done;
      if !carry <> 0 then (r.(!used) <- !carry; incr used)
    done;
    Array.sub r 0 !used
  let to_decimal budget a =
    let n = Array.length a in
    if n = 0 then "0" else begin
      let work = make budget n and length = ref n and chunks = ref [] in
      Array.blit a 0 work 0 n;
      while !length > 0 do
        let r = ref 0 in
        for i = !length - 1 downto 0 do
          tick budget;
          let u = (!r lsl bits) lor work.(i) in
          work.(i) <- u / chunk;
          r := u mod chunk
        done;
        chunks := !r :: !chunks;
        while !length > 0 && work.(!length - 1) = 0 do decr length done
      done;
      (match budget with Some b -> Sexp_budget.reserve b (10. *. float n) | None -> ());
      let text = Buffer.create (10 * n) in
      List.iteri (fun i c ->
          tick budget;
          Buffer.add_string text (if i = 0 then string_of_int c else Printf.sprintf "%09d" c)) !chunks;
      Buffer.contents text
    end
end

module Z = struct
  type t = {sign : int; mag : int array}
  let zero = {sign = 0; mag = [||]}
  let one = {sign = 1; mag = Nat.one}
  let make sign mag = if Array.length mag = 0 then zero else {sign; mag}
  let is_one x = x.sign = 1 && Array.length x.mag = 1 && x.mag.(0) = 1
  (* Limbs are taken from the negative value, whose range includes [min_int]. *)
  let of_int n =
    let rec limbs m = if m = 0 then [] else - (m mod Nat.base) :: limbs (m / Nat.base) in
    make (Int.compare n 0) (Array.of_list (limbs (if n > 0 then - n else n)))
  let to_int x =
    match x.mag with
    | [||] -> Some 0
    | [|a|] -> Some (x.sign * a)
    | [|a; b|] -> Some (x.sign * ((b lsl Nat.bits) lor a))
    | [|a; b; c|] when c < 4 -> Some (x.sign * ((c lsl (2 * Nat.bits)) lor (b lsl Nat.bits) lor a))
    | [|0; 0; 4|] when x.sign < 0 -> Some min_int
    | _ -> None
  let negate x = {x with sign = - x.sign}
  let abs x = {x with sign = Int.abs x.sign}
  let compare x y =
    if x.sign <> y.sign then Int.compare x.sign y.sign else x.sign * Nat.compare None x.mag y.mag
  let add budget x y =
    if x.sign = 0 then y else if y.sign = 0 then x
    else if x.sign = y.sign then make x.sign (Nat.add budget x.mag y.mag)
    else
      let c = Nat.compare budget x.mag y.mag in
      if c = 0 then zero
      else if c > 0 then make x.sign (Nat.sub budget x.mag y.mag)
      else make y.sign (Nat.sub budget y.mag x.mag)
  let sub budget x y = add budget x (negate y)
  let mul budget x y = make (x.sign * y.sign) (Nat.mul budget x.mag y.mag)
  let divmod budget x y =
    let q, r = Nat.divmod budget x.mag y.mag in
    make (x.sign * y.sign) q, make x.sign r
  let gcd budget x y = make 1 (Nat.gcd budget x.mag y.mag)
  let of_decimal budget s =
    let n = String.length s in
    let start = if n > 0 && (s.[0] = '-' || s.[0] = '+') then 1 else 0 in
    let rec digits i = i = n || (Nat.tick budget; s.[i] >= '0' && s.[i] <= '9' && digits (i + 1)) in
    if start = n || not (digits start) then None
    else Some (make (if s.[0] = '-' then -1 else 1) (Nat.of_digits budget s start))
  let to_decimal budget x =
    let text = Nat.to_decimal budget x.mag in
    if x.sign < 0 then "-" ^ text else text
end

module Integer = struct
  type t = Z.t
  let zero = Z.zero
  let one = Z.one
  let of_int = Z.of_int
  let to_int = Z.to_int
  let sign (x : t) = x.Z.sign
  let negate = Z.negate
  let abs = Z.abs
  let compare = Z.compare
  let equal x y = compare x y = 0
  let add budget = Z.add (Some budget)
  let sub budget = Z.sub (Some budget)
  let mul budget = Z.mul (Some budget)
  let divmod budget = Z.divmod (Some budget)
  let gcd budget = Z.gcd (Some budget)
  let of_decimal budget = Z.of_decimal (Some budget)
  let to_decimal budget = Z.to_decimal (Some budget)
end

type t =
  | Integer of Integer.t
  | Ratio of Integer.t * Integer.t
  | Double of float

let integer n = Integer n
let of_int n = Integer (Z.of_int n)
let double x = Double x
let is_exact = function Integer _ | Ratio _ -> true | Double _ -> false

let reduce budget (n : Z.t) (d : Z.t) =
  if d.Z.sign = 0 then raise Division_by_zero
  else if n.Z.sign = 0 then Integer Z.zero
  else begin
    let g = Z.gcd budget n d in
    let quotient x = if Z.is_one g then x else fst (Z.divmod budget x g) in
    let n = quotient n and d = quotient d in
    let n, d = if d.Z.sign < 0 then Z.negate n, Z.negate d else n, d in
    if Z.is_one d then Integer n else Ratio (n, d)
  end

let ratio budget n d = reduce (Some budget) n d

let negate = function
  | Integer n -> Integer (Z.negate n)
  | Ratio (n, d) -> Ratio (Z.negate n, d)
  | Double x -> Double (-. x)

(* The double nearest to [(m + f) * 2^e], ties to even, for a non-zero
   magnitude [m] and a fraction [0 <= f < 1] that is non-zero when [sticky].
   A sticky [m] must have at least 55 bits, so that it is always shifted. *)
let round_scaled budget m sticky e =
  let length = Nat.bit_length m in
  let unit = max (length + e - 53) (-1074) in
  let shift = unit - e in
  if shift <= 0 then Float.ldexp (float (Nat.bits_from m 0)) e
  else if shift > length then 0.
  else begin
    let kept = Nat.bits_from m shift in
    let above = sticky || Nat.low_bits_set budget m (shift - 1) in
    let up = Nat.test_bit m (shift - 1) && (above || kept land 1 = 1) in
    Float.ldexp (float (if up then kept + 1 else kept)) unit
  end

(* The double nearest to [n / d] for non-zero magnitudes: the quotient is
   computed to 55 bits or more, and what it drops only breaks ties. *)
let quotient_to_double budget n d =
  let s = 55 + Nat.bit_length d - Nat.bit_length n in
  let scaled = if s >= 0 then Nat.shift_left budget n s else Nat.shift_right budget n (- s) in
  let dropped = s < 0 && Nat.low_bits_set budget n (- s) in
  let q, r = Nat.divmod budget scaled d in
  round_scaled budget q (dropped || Array.length r <> 0) (- s)

(* An exact value is never a negative zero, but a negative one too small for a
   double rounds to [-0.0], as IEEE rounding of a negative value does. *)
let exact_to_double budget (n : Z.t) (d : Z.t) =
  if n.Z.sign = 0 then 0. else
    let x =
      if Z.is_one d then round_scaled budget n.Z.mag false 0
      else quotient_to_double budget n.Z.mag d.Z.mag
    in
    if n.Z.sign < 0 then -. x else x

let to_double budget = function
  | Integer n -> exact_to_double (Some budget) n Z.one
  | Ratio (n, d) -> exact_to_double (Some budget) n d
  | Double x -> x

(* A finite [x >= 0] as [(m, e)] with [x = m * 2^e]. *)
let decompose x =
  let image = Int64.bits_of_float x in
  let exponent = Int64.to_int (Int64.shift_right_logical image 52) land 0x7ff in
  let fraction = Int64.to_int (Int64.logand image 0xF_FFFF_FFFF_FFFFL) in
  if exponent = 0 then fraction, -1074 else fraction lor (1 lsl 52), exponent - 1075

let exact_of_double budget x =
  let rec strip m e = if e < 0 && m land 1 = 0 then strip (m lsr 1) (e + 1) else m, e in
  let m, e = decompose (Float.abs x) in
  let m, e = if m = 0 then 0, 0 else strip m e in
  let sign = if x < 0. then -1 else 1 in
  if e >= 0 then Integer (Z.make sign (Nat.shift_left budget (Nat.of_small m) e))
  else Ratio (Z.make sign (Nat.of_small m), Z.make 1 (Nat.shift_left budget Nat.one (- e)))

let to_exact budget = function
  | Double x -> if Float.is_finite x then Some (exact_of_double (Some budget) x) else None
  | exact -> Some exact

let fraction = function
  | Integer n -> n, Z.one
  | Ratio (n, d) -> n, d
  | Double _ -> invalid_arg "Sexp_number.fraction"

let compare_exact budget x y =
  let (n, d), (m, e) = fraction x, fraction y in
  if n.Z.sign <> m.Z.sign || n.Z.sign = 0 then Int.compare n.Z.sign m.Z.sign
  else if Z.is_one d && Z.is_one e then Z.compare n m
  else Z.compare (Z.mul budget n e) (Z.mul budget m d)

let compare budget x y =
  let budget = Some budget in
  let against x exact =
    if Float.is_nan x then None
    else if Float.is_finite x then Some (compare_exact budget (exact_of_double budget x) exact)
    else Some (if x > 0. then 1 else -1)
  in
  match x, y with
  | Double x, Double y ->
      if Float.is_nan x || Float.is_nan y then None else Some (if x < y then -1 else if x > y then 1 else 0)
  | Double x, exact -> against x exact
  | exact, Double y -> Option.map Int.neg (against y exact)
  | _ -> Some (compare_exact budget x y)

let arithmetic exact ieee budget x y =
  if is_exact x && is_exact y then exact (Some budget) (fraction x) (fraction y)
  else Double (ieee (to_double budget x) (to_double budget y))

let sum sign budget (n, d) (m, e) =
  if Z.is_one d && Z.is_one e then Integer (sign budget n m)
  else reduce budget (sign budget (Z.mul budget n e) (Z.mul budget m d)) (Z.mul budget d e)

let add = arithmetic (sum Z.add) ( +. )
let sub = arithmetic (sum Z.sub) ( -. )
let mul =
  arithmetic (fun budget (n, d) (m, e) ->
      if Z.is_one d && Z.is_one e then Integer (Z.mul budget n m)
      else reduce budget (Z.mul budget n m) (Z.mul budget d e)) ( *. )
let div =
  arithmetic (fun budget (n, d) (m, e) -> reduce budget (Z.mul budget n e) (Z.mul budget d m)) ( /. )

(* The double nearest to [m * 10^e] for a magnitude [m]. *)
let scaled_decimal m e =
  if Array.length m = 0 then 0.
  else if e >= 0 then round_scaled None (Nat.mul None m (Nat.pow None [|10|] e)) false 0
  else quotient_to_double None m (Nat.pow None [|10|] (- e))

(* Significant digits kept from a literal. A double, or the middle of two
   neighbouring doubles, has fewer than 800 significant decimal digits, so the
   digits beyond them only tell whether the value lies above the kept prefix:
   a final 1 stands for them. This bounds the work whatever the literal. *)
let kept_digits = 800

let double_of_decimal s =
  let fail () = invalid_arg "Sexp_number.double_of_decimal" in
  let n = String.length s in
  let rec digits i = if i < n && s.[i] >= '0' && s.[i] <= '9' then digits (i + 1) else i in
  let signed i = if i < n && (s.[i] = '-' || s.[i] = '+') then i + 1 else i in
  let start = signed 0 in
  let dot = digits start in
  let fraction, stop = if dot < n && s.[dot] = '.' then dot + 1, digits (dot + 1) else dot, dot in
  if dot = start || (fraction > dot && stop = fraction) then fail ();
  let exponent =
    if stop = n then 0 else begin
      if s.[stop] <> 'e' && s.[stop] <> 'E' then fail ();
      let first = signed (stop + 1) in
      if first = n || digits first <> n then fail ();
      (* Saturated: beyond the range of a double, the magnitude is irrelevant. *)
      let value = ref 0 in
      for i = first to n - 1 do
        value := min (!value * 10 + Char.code s.[i] - 48) 1_000_000_000_000
      done;
      if s.[stop + 1] = '-' then - !value else !value
    end
  in
  let kept = Buffer.create 32 and exponent = ref exponent and beyond = ref false in
  for i = start to stop - 1 do
    if s.[i] <> '.' then
      if Buffer.length kept < kept_digits then begin
        if s.[i] <> '0' || Buffer.length kept > 0 then Buffer.add_char kept s.[i];
        if i >= fraction then decr exponent
      end else begin
        if s.[i] <> '0' then beyond := true;
        if i < fraction then incr exponent
      end
  done;
  if !beyond then (Buffer.add_char kept '1'; decr exponent);
  let count = Buffer.length kept in
  (* The value lies in [10^(count + exponent - 1), 10^(count + exponent)). *)
  let x =
    if count = 0 || count + !exponent < -330 then 0.
    else if count + !exponent > 310 then infinity
    else scaled_decimal (Nat.of_digits None (Buffer.contents kept) 0) !exponent
  in
  if s.[0] = '-' then -. x else x

let shortest_decimal x =
  if not (Float.is_finite x) || x = 0. then invalid_arg "Sexp_number.shortest_decimal";
  let x = Float.abs x in
  let m, e = decompose x in
  let low = Nat.pow None [|10|] 17 and high = Nat.pow None [|10|] 18 in
  (* The 18 leading digits of [x], truncated, for [10^k <= x < 10^(k+1)],
     and whether they dropped anything. *)
  let rec leading k =
    let p = 17 - k in
    let n = Nat.mul None (Nat.shift_left None (Nat.of_small m) (max e 0)) (Nat.pow None [|10|] (max p 0)) in
    let d = Nat.mul None (Nat.shift_left None Nat.one (max (- e) 0)) (Nat.pow None [|10|] (max (- p) 0)) in
    let q, r = Nat.divmod None n d in
    if Nat.compare None q high >= 0 then leading (k + 1)
    else if Nat.compare None q low < 0 then leading (k - 1)
    else k, Nat.bits_from q 0, Array.length r <> 0
  in
  let k, digits, dropped = leading (int_of_float (Float.floor (Float.log10 x))) in
  let reads_back count c = scaled_decimal (Nat.of_small c) (k - count + 1) = x in
  (* The decimals that read back as [x] form an interval around it, so among
     the multiples of one power of ten only the two that enclose [x] matter.
     Seventeen digits always read back. *)
  let rec shortest count unit =
    let below = digits / unit and rest = digits mod unit in
    let exact = rest = 0 && not dropped in
    let low = reads_back count below and high = (not exact) && reads_back count (below + 1) in
    if count < 17 && not (low || high) then shortest (count + 1) (unit / 10)
    else begin
      let nearer_high = rest > unit / 2 || (rest = unit / 2 && (dropped || below land 1 = 1)) in
      let chosen = if low && high then (if nearer_high then below + 1 else below)
        else if high then below + 1 else below in
      (* Only [10], for the power of ten above [x], has a zero to remove. *)
      let text = string_of_int chosen in
      let last = ref (String.length text) in
      while text.[!last - 1] = '0' do decr last done;
      String.sub text 0 !last, k + String.length text - count
    end
  in
  shortest 1 100_000_000_000_000_000
