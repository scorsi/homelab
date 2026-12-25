open Sites

let command = ["command", "0"]
let run_roles =
  ["command", "0"; "holder", "0.1"; "supervisor", "0.1.1"; "program", "0.1.1.1"]
let process_roles =
  ["runner", "0.1.1.1"; "helper", "0.1.1.1.1"; "first", "0.1.1.1.1.1";
   "command", "0.1.1.1.1.1.1"]

let count_text = function
  | Times n -> string_of_int n
  | Optional -> "?"
  | Some_ -> "+"
  | Any -> "*"

let effect_text = function
  | Fails -> "fails"
  | Ignored -> "ignored"
  | Outside -> "outside"

(* Fingerprints of the reviewed data rows, one per phase. They pin each
   step, role, call, count, effect and the order, without pinning comments. *)
let inventories =
  ["acquire", command, ["acquire", 7, "d55a1e732d4a5c947cc5e6f34895241a"];
   "prepare", command, ["prepare", 3, "e1cf72a71a1cd13d893703f6d6f51dfa"];
   "run", run_roles, ["run", 102, "14b867fa33a05242da62b916e8ed55fb"];
   "wait", command, ["wait", 22, "1e0ec747fab75e89f0b1c3b545b6e97a"];
   "remove", command,
   ["remove", 33, "c0cea8e7cebd2bbd79fbf530c70478f2";
    "wide", 10, "8161eef3985f36e3e0c8b00c09e5d4ad";
    "reopen", 18, "34c668816c2f0e40c6d54d9a7027baf5"];
   "passes", ["probe", "0"],
   ["create", 22, "a1359b00068c9ff25c72e97e285c774e";
    "open", 12, "af29921fb22ac3a61cc85894f90f42d0";
    "publish", 14, "d3f0eae467e22ab4f040647764aaffb5";
    "replace", 13, "20793b85837e48b4d8e2ae906cf50241";
    "lookup", 5, "c02147a66ba78b336afcf75bfe2853f4"];
   "process", process_roles,
   ["open", 13, "999d973878ce9c35effb4909060aafb1";
    "start", 37, "41a62d1a512e61009c8b55d2427cd9df";
    "read", 5, "3fc1d103eb918e4f5ff1d71fe6009e56";
    "empty-read", 4, "486bcb3875aeae23026ca8c830552a50";
    "export", 37, "da9fc8116e077c71c45c659d7c5f6961";
    "run", 91, "a5a1ff42578127fbf2eccf8681d1225d";
    "empty-input", 89, "588541a7e483e98536fe6d49e0247064";
    "drain", 90, "6c1176aa7e64d7bd2958285371ac7e7a";
    "expired", 94, "c4b8aab4042273cb2f82a6e7d5e1dd95";
    "first-killed", 45, "6c7bcd279490da9fd326fbe1aebb582a"]]

let outside_inventory =
  ["brk"; "exit_group"; "futex"; "getegid"; "geteuid"; "getpid"; "getppid"; "lseek";
   "madvise"; "mmap"; "mprotect"; "munmap"; "rt_sigaction"; "rt_sigprocmask";
   "rt_sigreturn"; "set_robust_list"; "sigaltstack"; "umask"; "restart_syscall"]

let check_inventory (name, expected_roles, expected_phases) () =
  let table = read ~tables:"tables" ~name in
  if table.roles <> expected_roles then failwith (table.file ^ ": roles differ");
  if phases table <> List.map (fun (phase, _, _) -> phase) expected_phases then
    failwith (table.file ^ ": phases differ");
  List.iter
    (fun (phase, count, fingerprint) ->
      let lines = List.filter (fun (line : line) -> line.phase = phase) table.lines in
      let rows =
        List.map (fun (line : line) ->
          Printf.sprintf "%s %s %s %s %s %s\n" line.phase line.step line.role line.call
            (count_text line.count) (effect_text line.expectation)) lines
      in
      let seen = Digest.to_hex (Digest.string (String.concat "" rows)) in
      if List.length lines <> count || seen <> fingerprint then
        failwith (Printf.sprintf "%s: phase %s: expected %d rows (%s), saw %d (%s)"
                    table.file phase count fingerprint (List.length lines) seen);
      let names = List.map snd (cases table ~phase) in
      if List.length names <> List.length (List.sort_uniq String.compare names) then
        failwith (table.file ^ ": duplicate case name in " ^ phase);
      List.iter
        (fun (line : line) ->
          if line.expectation <> Outside && List.mem line.call outside_inventory then
            failwith (Printf.sprintf "%s:%d: %s is globally outside" table.file line.number line.call))
        lines)
    expected_phases

let fixture =
  of_text ~file:"fixture.sites"
    "# document and section\n\nsites 1\nrole parent 0\nrole child 0.1\n\
     run A parent write 1 fails\nrun A parent write 2 fails\n\
     run A parent getpid 1 outside\nrun B parent close ? ignored\n\
     run C parent pselect6 + fails\nrun C child read 1 fails\n\
     run C parent read + fails\nrun C parent read + fails\n\
     run C parent write * outside\nrun D parent close 1 outside\n\
     other A child read 1 fails\n"

let check expected seen =
  if expected <> seen then failwith "decoded value differs from the expected fields"

let parsed_fields () =
  check "fixture.sites" fixture.file;
  check ["parent", "0"; "child", "0.1"] fixture.roles;
  check ["run"; "other"] (phases fixture);
  check ["parent", "0"; "child", "0.1"] (roles fixture ~phase:"run");
  check ["child", "0.1"] (roles fixture ~phase:"other");
  let row number phase step role call count expectation : line =
    {number; phase; step; role; call; count; expectation}
  in
  check
    [row 6 "run" "A" "parent" "write" (Times 1) Fails;
     row 7 "run" "A" "parent" "write" (Times 2) Fails;
     row 8 "run" "A" "parent" "getpid" (Times 1) Outside;
     row 9 "run" "B" "parent" "close" Optional Ignored;
     row 10 "run" "C" "parent" "pselect6" Some_ Fails;
     row 11 "run" "C" "child" "read" (Times 1) Fails;
     row 12 "run" "C" "parent" "read" Some_ Fails;
     row 13 "run" "C" "parent" "read" Some_ Fails;
     row 14 "run" "C" "parent" "write" Any Outside;
     row 15 "run" "D" "parent" "close" (Times 1) Outside;
     row 16 "other" "A" "child" "read" (Times 1) Fails]
    fixture.lines

let refusal ?reason location run =
  match run () with
  | _ -> failwith "accepted invalid sites data"
  | exception Failure message ->
      let expected = location ^ Option.value ~default:"" reason in
      if (match reason with
          | Some _ -> message <> expected
          | None -> not (String.starts_with ~prefix:location message) || message = location)
      then failwith (Printf.sprintf "expected %S, saw %S" expected message)

let table_refusals =
  let inv ?reason line text () =
    refusal ?reason (Printf.sprintf "invalid.sites:%d: " line)
      (fun () -> of_text ~file:"invalid.sites" text)
  in
  let row text = "sites 1\nrole parent 0\n" ^ text ^ "\n" in
  ["header version", inv 1 "sites 2\n";
   "first line must be the header", inv 2 "# a comment\nrole parent 0\nsites 1\n";
   "duplicate role name", inv 3 "sites 1\nrole parent 0\nrole parent 0.1\n";
   "duplicate role place", inv 3 "sites 1\nrole parent 0\nrole child 0\n";
   "role declared too late", inv 2 "sites 1\nrun A parent read 1 fails\nrole parent 0\n";
   "role at invalid place", inv 2 "sites 1\nrole parent 1.0\n";
   "unknown role", inv 3 (row "run A child read 1 fails");
   "extra space", inv 3 (row "run A  parent read 1 fails");
   "tab separator", inv 3 (row "run A\tparent read 1 fails");
   "zero count", inv 3 (row "run A parent read 0 fails");
   "negative count", inv 3 (row "run A parent read -1 fails");
   "unknown effect", inv 3 (row "run A parent read 1 skip");
   "no effect", inv 3 (row "run A parent read 1");
   "counted line after an uncounted line",
   inv ~reason:"a counted read follows an uncounted one in step A" 4
     (row "run A parent read + fails\nrun A parent read 1 fails");
   "outside has one name per line", (fun () ->
     refusal "outside:3: " (fun () -> outside_of_text ~file:"outside" "# comment\n\nread write\n"));
   "outside names are unique", (fun () ->
     refusal "outside:3: " (fun () -> outside_of_text ~file:"outside" "read\n# comment\nread\n"))]

let recorded name index : Reader.call =
  {index; name; arguments = []; returned = Some (Value 0L)}

let calls names = List.mapi (fun n name -> recorded name (n + 1)) names

let align_parent ?(span = Whole) observed =
  align fixture ~outside:["getpid"] ~phase:"run" ~role:"parent" ~span ~calls:observed

let sample ~optional ~loop =
  let close = if optional then ["close"] else [] in
  ["write"; "close"; "write"; "getpid"; "write"; "write"] @ close @ loop @ ["close"; "write"]
  |> calls

let baseline_names () =
  let list = cases fixture ~phase:"run" in
  check
    ["run trace agrees call by call";
     "run A parent write occurrence 1";
     "run A parent write occurrence 2";
     "run A parent write occurrence 3";
     "run B parent close each occurrence";
     "run C parent pselect6 each occurrence";
     "run C child read occurrence 1";
     "run C parent read each occurrence"]
    (List.map snd list);
  let span = Between {first = 3; last = 12} in
  let observed = sample ~optional:true ~loop:["read"; "write"; "pselect6"; "read"] in
  match align_parent ~span observed with
  | Error {expected; seen} -> failwith ("expected " ^ expected ^ "; saw " ^ seen)
  | Ok sites ->
      let fields (site : site) = name site, site.rank, site.index, site.line, site.expectation in
      check
        ["run A parent write occurrence 1", 2, 3, 6, Fails;
         "run A parent write occurrence 2", 3, 5, 7, Fails;
         "run A parent write occurrence 3", 4, 6, 7, Fails;
         "run B parent close occurrence 1", 2, 7, 9, Ignored;
         "run C parent read occurrence 1", 1, 8, 12, Fails;
         "run C parent write occurrence 1", 5, 9, 14, Outside;
         "run C parent pselect6 occurrence 1", 1, 10, 10, Fails;
         "run C parent read occurrence 2", 2, 11, 13, Fails;
         "run D parent close occurrence 1", 3, 12, 15, Outside]
        (List.map fields sites);
      check [[]; [3]; [5]; [6]; [7]; [10]; []; [8; 11]]
        (List.map (fun (case, _) ->
           List.map (fun (site : site) -> site.index) (sites_of fixture case sites)) list);
      let site = List.nth sites 1 in
      check Reader.{place = "0"; call = "write"; occurrence = 3;
                    action = Error "EIO"; moment = At_entry}
        (rule site (Error "EIO") At_entry)

let optional_absent () =
  let observed = sample ~optional:false ~loop:["read"; "read"; "pselect6"] in
  match align_parent ~span:(Between {first = 3; last = 10}) observed with
  | Error {expected; seen} -> failwith ("expected " ^ expected ^ "; saw " ^ seen)
  | Ok sites ->
      let case = List.nth (cases fixture ~phase:"run") 4 |> fst in
      check [] (sites_of fixture case sites)

let mismatches () =
  let mismatch names =
    match align_parent (calls names) with
    | Error {expected; seen} when expected <> "" && seen <> "" && expected <> seen -> ()
    | Error _ -> failwith "difference does not explain the mismatch"
    | Ok _ -> failwith "accepted calls that differ from the table"
  in
  mismatch ["write"; "write"; "read"; "read"; "pselect6"; "close"];
  mismatch ["write"; "write"; "write"; "read"; "pselect6"; "close"];
  mismatch ["write"; "write"; "write"; "close"; "close"; "read"; "read"; "pselect6"; "close"];
  mismatch ["write"; "write"; "write"; "pselect6"; "read"; "read"; "close"; "openat"]

let outside_conflict () =
  match align fixture ~outside:["write"] ~phase:"run" ~role:"parent" ~span:Whole ~calls:[] with
  | _ -> failwith "accepted a fault site listed globally outside"
  | exception Failure _ -> ()

let restarted_rank () =
  let table = of_text ~file:"rank.sites" "sites 1\nrole parent 0\nrun A parent read 1 fails\n" in
  let events =
    Reader.of_text ~file:"rank.trace"
      "tracer 1\nprocess 0 42\nenter 0 1 read 3<> - 1\nexit 0 1 error ERESTARTSYS\n\
       again 0 2 read 3<> - 1\nexit 0 2 ok 1\nenter 0 4 read 3<> - 1\nexit 0 4 ok 0\n"
  in
  match align table ~outside:[] ~phase:"run" ~role:"parent"
          ~span:(Between {first = 4; last = 4}) ~calls:(Reader.calls events "0") with
  | Ok [site] ->
      check ("run A parent read occurrence 1", 2, 4)
        (name site, site.rank, site.index)
  | Ok _ -> failwith "expected one site in the span"
  | Error {expected; seen} -> failwith ("expected " ^ expected ^ "; saw " ^ seen)

let () =
  let cases =
    List.map (fun ((name, _, _) as inventory) -> name ^ ".sites inventory", check_inventory inventory)
      inventories
    @ ["outside inventory", (fun () -> check outside_inventory (read_outside ~tables:"tables"));
       "outside comments and blanks", (fun () ->
         check ["read"; "write"] (outside_of_text ~file:"outside" "# comment\n\nread\nwrite\n"));
       "table fields, lines, role order and phases", parsed_fields;
       "case names, interleaved loop, span and rule rank", baseline_names;
       "optional and zero-or-more calls can be absent", optional_absent;
       "baseline differences", mismatches;
       "an interrupted call before the span counts once", restarted_rank;
       "global outside conflicts with fault sites", outside_conflict] @ table_refusals
  in
  let failed =
    List.fold_left
      (fun failed (name, run) ->
        match run () with
        | () -> Printf.printf "PASS %s\n%!" name; failed
        | exception error ->
            Printf.printf "FAIL %s\n%!" name;
            Printf.eprintf "%s: %s\n%!" name (Printexc.to_string error);
            failed + 1)
      0 cases
  in
  Printf.printf "%d passed, %d failed\n%!" (List.length cases - failed) failed;
  if failed <> 0 then exit 1
