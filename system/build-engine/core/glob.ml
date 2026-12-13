let matches pattern name =
  let m = String.length pattern and n = String.length name in
  let rec loop p i star retry =
    if p < m && pattern.[p] = '*' then loop (p+1) i p i
    else if i = n then p = m
    else if p < m && pattern.[p] = name.[i] then loop (p+1) (i+1) star retry
    else if star >= 0 then loop (star+1) (retry+1) star (retry+1)
    else false
  in loop 0 0 (-1) 0

let glob_matches glob path =
  let parts = Array.of_list glob and names = Array.of_list path in
  let m = Array.length parts and n = Array.length names in
  let memo = Array.make_matrix (m+1) (n+1) None in
  let rec loop p i = match memo.(p).(i) with
    | Some b -> b
    | None ->
        let b =
          if p = m then i = n
          else if parts.(p) = "**" then loop (p+1) i || (i < n && loop p (i+1))
          else i < n && matches parts.(p) names.(i) && loop (p+1) (i+1)
        in
        memo.(p).(i) <- Some b;
        b
  in loop 0 0
