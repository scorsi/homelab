(* A successful declaration after each limit failure must start with an empty
   environment and declaration set. *)
let header = "(build-language 1)\n"
let source text = header ^ text
let time = Some 4000.
let memory = Some (128. *. 1024. *. 1024.)

let reader ?(chunk = max_int) text =
  let offset = ref 0 in
  fun buf pos len ->
    let n = min chunk (min len (String.length text - !offset)) in
    Bytes.blit_string text !offset buf pos n;
    offset := !offset + n;
    n

let interpret text = Evaluator.interpret ~read:(reader text)

let expect ?message:expected_message ?position code text time memory =
  match interpret text time memory with
  | exception Budget.Error (actual, message, pos) ->
      let coordinates = Option.map (fun (p : Budget.position) -> p.line, p.column) pos in
      let show = function None -> "unlocated" | Some (line, col) -> Printf.sprintf "%d:%d" line col in
      if code <> actual ||
         not (Option.fold ~none:(message <> "") ~some:(String.equal message) expected_message) ||
         not (Option.fold ~none:true ~some:(Option.equal (=) coordinates) position) then
        failwith (Printf.sprintf "wanted %s (%s), received %s (%s: %s): %s"
                    code (show (Option.join position)) actual (show coordinates) message text)
  | _ -> failwith (Printf.sprintf "expected %s: %s" code text)

let project text expected =
  let bytes = interpret (source text) time memory in
  assert (Formats.declaration bytes = (expected, []));
  bytes

let target ?(edition = "2024") ?(optimize = {|"s"|}) ?(crate = "valid_crate")
    ?(flags = {|'("-Cpanic=unwind")|}) rule extra =
  Printf.sprintf {|(project "p")
    (%s "target" #:visibility 'project #:toolchain 'rust #:platform "x86_64-unknown-linux-gnu"
     #:edition "%s" #:optimize %s #:crate "%s" #:flags %s #:root "lib.rs"
     #:srcs (list "lib.rs") #:links null %s)|}
    rule edition optimize crate flags extra

let read_limits good =
  let tiny text = Evaluator.interpret ~read:(reader ~chunk:1 text) time memory in
  let bytes = project good "ok" in
  assert (tiny (source good) = bytes);
  assert (tiny (source ("\xe2\x80\x83" ^ good ^ " ; caf\xc3\xa9")) = bytes);
  (match tiny (source (good ^ " ; \xc3(")) with
   | exception Budget.Error ("syntax", "the build file is not UTF-8", Some {line = 2; column = 18}) -> ()
   | _ -> failwith "expected a syntax error for invalid UTF-8 split between reads");

  let limit = 65_536 in
  let delivered = ref 0 in
  let read buf pos len =
    let n = min len (4 * limit - !delivered) in
    Bytes.fill buf pos n ' ';
    delivered := !delivered + n;
    n
  in
  (match Evaluator.interpret ~read time (Some (float limit)) with
   | exception Budget.Error ("memory-limit", _, None) -> assert (0 < !delivered && !delivered <= limit + 1)
   | _ -> failwith "expected a memory limit while reading an oversized source");

  let calls = ref 0 in
  let slow = reader ~chunk:1 (source good) in
  let read buf pos len =
    incr calls;
    let until = Platform.monotonic_time () +. 0.3 in
    while Platform.monotonic_time () < until do () done;
    slow buf pos len
  in
  (match Evaluator.interpret ~read (Some 250.) memory with
   | exception Budget.Error ("time-limit", _, None) -> assert (!calls = 1)
   | _ -> failwith "expected a time limit after the first slow read");
  assert (project good "ok" = bytes)

let diagnostics () =
  let at line col code text = expect ~position:(Some (line, col)) code (source text) time memory in
  at 3 10 "syntax" "; comment before an unterminated string\n(project \"unfinished";
  at 3 17 "prohibited" "(project \"p\")\n  (if #f (list (forbidden)) #t)";
  at 4 3 "invalid" "(project \"p\")\n(rust-test \"x\"\n  #:unknown null)";
  at 4 3 "invalid" "(project \"p\")\n(rust-test \"x\" #:visibility 'public\n  #:visibility 'project)";
  at 3 3 "runtime" "(project \"p\")\n  (length (glob \"*.rs\"))";
  at 2 15 "runtime" "(define (f x) (car x))\n(f null)";
  at 2 10 "prohibited" "\"é🙂\" forbidden";
  at 4 14 "prohibited" " ; line comment\n#| multi\n #| é |# |# forbidden";
  at 3 4 "syntax" "; a line\n   #| unclosed";
  at 2 4 "syntax" "é \xff";
  at 3 1 "invalid" "; no project\n"

let schema_codec () =
  let open Declaration in
  let ok = function Ok x -> x | Error _ -> failwith "expected valid widget declaration" in
  let steps = field "steps" (Texts (Token, Sequence {unique = false})) in
  let tags = field "tags" (Texts (Token, Set)) in
  let registry = ok (registry [schema ~rule:"widget" [Field steps; Field tags]]) in
  let ticks = ref 0 in
  let tick () = incr ticks in
  let target = ok (validate ~tick registry ~rule:"widget" ~name:"one"
      ["tags", Items [Str "z"; Str "a"]; "steps", Items [Str "z"; Str "a"; Str "z"]]) in
  assert (!ticks > 5);
  assert (get target tags = Some ["a"; "z"]);
  assert (get target steps = Some ["z"; "a"; "z"]);
  assert (get target (field "tags" Sources) = None);
  let project = ok (project ~tick ~name:"widgets" [target]) in
  assert (decode_declaration registry (encode_declaration project) = Ok project);
  let bundle = ok (encode_bundle ["widgets", project; "", project]) in
  assert (decode_bundle registry bundle = Ok ["", project; "widgets", project])

let () =
  schema_codec ();
  let good = {|(project "ok")|} in
  expect ~position:None "limit-missing" "not even read" None memory;
  expect ~position:None "limit-missing" "not even read" time None;
  expect ~position:None "invalid" (source good) (Some 0.) memory;
  expect "invalid" (source good) time (Some (-1.));
  expect "time-limit" (source (good ^ "\n(define (spin) (spin)) (spin)")) (Some 1500.) memory;
  (* Each tail call retains one new pair. Give this finite amount of growth
     headroom under load without changing the memory ceiling or the expected code. *)
  expect "memory-limit" (source (good ^ "\n(define (grow x) (grow (cons x x))) (grow null)"))
    (Some 600_000.) (Some (32. *. 1024. *. 1024.));
  assert (project good "ok" = Common.unhex "48424c440101020000006f6b00000000");
  read_limits good;
  diagnostics ();
  List.iter (fun text -> expect "prohibited" (source (good ^ "\n" ^ text)) time memory)
    ["(require base)"; {|(open-input-file "x")|}; "(current-seconds)";
     "(eval '(+ 1 2))"; {|(if #f (load "x") #f)|};
     "(module a base 3)"; "(project (f 3))"];
  List.iter (fun text -> expect "syntax" (source text) time memory)
    ["#reader base 1"; "#lang other"; "#.(current-seconds)"; "#~"; "(";
     "#1=(a . #1#)"; "#(a)"; "#&1"; "#\\x"; {|#rx"a"|}; "(a . b)";
     "(#%app + 1 2)"; "[+ 1 2]"; "{+ 1 2}"; "#true"; "#x42"; "#e1.1"; "+inf.0";
     {|(project "\q")|}; {|(project "\u006f")|}];
  expect ~message:"the build file is not UTF-8" "syntax" (source "\xff") time memory;
  List.iter (fun text ->
      expect ~message:"unexpected end of the build file" "syntax" (source text) time memory)
    ["'"; "\""];
  expect "syntax" "(build-language 2)\n(project \"store\")" time memory;
  expect "syntax" "(build-language 1) \n(project \"store\")" time memory;
  List.iter (fun text -> expect "runtime" (source text) time memory)
    [{|(length (glob "*.rs"))|}; {|(map (lambda (x) x) (glob "*.rs"))|};
     {|(equal? (list (glob "a")) (list (glob "b")))|}; {|(if (glob "*.rs") 1 2)|};
     {|(glob "*.rs")|}; {|(list (glob "*.rs"))|}; {|(project (glob "a"))|};
     "(car null)"];
  List.iter (fun text -> expect "invalid" (source text) time memory)
    [""; {|(project "Uppercase")|}; {|(project "a") (project "b")|};
     target "rust-binary" "";
     target "rust-binary" {|#:output "a" #:output "b"|};
     target "rust-library" {|#:output "a"|};
     target "rust-staticlib" {|#:unknown null|};
     target "rust-test" {|#:modules null|};
     target ~edition:"2027" "rust-test" "";
     target ~optimize:"2" "rust-test" "";
     target ~optimize:{|"4"|} "rust-test" "";
     target ~crate:"crate-name" "rust-test" "";
     target ~flags:{|'("-Clinker=cc")|} "rust-test" "";
     target ~flags:{|'("-Cdebuginfo=1" "-Cdebuginfo=1")|} "rust-test" "";
     {|(glob "a**")|}; {|(glob "a?[b]{c}")|}; {|(glob "a//b")|}; {|(glob "a/../b")|};
    ];
  List.iter (fun (rule, extra, expected_rule, outputs) ->
      match interpret (source (target rule extra)) time memory |> Formats.declaration with
      | "p", [t] ->
          assert (t.rule = expected_rule && t.outputs = outputs && t.edition = "2024" &&
                  t.optimize = "s" && t.crate = "valid_crate")
      | _ -> failwith "expected a Rust target")
    ["rust-library", "", Rule.Library, ["libvalid_crate.rlib"];
     "rust-staticlib", "", Rule.Staticlib, ["libvalid_crate.a"];
     "rust-binary", {|#:output "my-bin"|}, Rule.Binary, ["my-bin"];
     "rust-test", "", Rule.Test, ["stderr"; "stdout"]];
  ignore (project {|(define (f n) (if (= n 0) "ok" (f (- n 1)))) (project (f 3))|} "ok");
  ignore (project {|(project (cond ("o" => (lambda (x) (string-append x "k")))))|} "ok");
  ignore (project {|; line
    #| outer #| inner |# outer |#
    #;(prohibited-error)
    (let* ((tail (cons 'k 'z)) (f (lambda xs (car xs))))
      (project (string-append "o" (symbol->string (f (car (cdr `(a ,(car tail)))))))))|} "ok");
  ignore (project {|(define (id x) x)
    (define (plus a b) (+ a b))
    (letrec ((odd? (lambda (n) (if (= n 0) #f (even? (- n 1)))))
             (even? (lambda (n) (if (= n 0) #t (odd? (- n 1))))))
      (project (string-append "p" (number->string
        (foldl plus 0 (map id (filter even? '(1 2 3 4))))))))|} "p6");
  ignore (project {|(project (let loop ((n 3)) (if (< 0 n) (loop (- n 1)) "ok")))|} "ok");
  ignore (project {|(project (if (string=? "\"\\\n\t" (string-append "\"" "\\" "\n" "\t")) "ok" "bad"))|} "ok");
  ignore (project {|(project (if (and (< 2/5 1/2) (not #f) (or #f #t)
      (= (+ 99999999999999999999999 1) (* 1000000000000 100000000000))
      (string=? (number->string (+ 1/4 1/4)) "1/2")
      (string=? (number->string 31 16) "1f")
      (string=? (number->string 1e9) "1000000000.0")
      (string=? (number->string 0.00001) "1e-5")
      (string=? (number->string 1e14) "1e+14")
      (string=? (number->string 100000000000000.1) "100000000000000.1")
      (not (= 9007199254740993 9007199254740992.0))
      (string=? "one") (< 1))
    "ok" "bad"))|} "ok");
  Common.report "PASS interpreter syntax, bounded reads, located diagnostics, limit recovery and computation"
