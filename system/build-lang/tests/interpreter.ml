(* A successful declaration after each limit failure must start with an empty
   environment and declaration set. *)
let header = "(build-language 3)\n"
let source text = header ^ text
let time = Some 4000.
let memory = Some (128. *. 1024. *. 1024.)

module D = Declaration
let ok = function Ok x -> x | Error _ -> failwith "expected valid widget declaration"
let steps = D.field "steps" (Texts (Token, Sequence {unique = false}))
let tags = D.field "tags" (Texts (Token, Set))
let mode = D.field "mode" (Text (Enum ["fast"; "slow"]))
let root = D.field "root" (Text Relative)
let sources = D.field "sources" Sources
let deps = D.field "deps" (Dependencies (Sequence {unique = false}))
let widget_registry = ok (D.registry [D.schema ~rule:"widget"
    [Field steps; Field tags; Field mode; Field root; Field sources; Field deps]])

let reader ?(chunk = max_int) text =
  let offset = ref 0 in
  fun buf pos len ->
    let n = min chunk (min len (String.length text - !offset)) in
    Bytes.blit_string text !offset buf pos n;
    offset := !offset + n;
    n

let interpret text = Evaluator.interpret widget_registry ~now:Sys.time ~read:(reader text)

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
  let project = interpret (source text) time memory in
  assert (project.name = expected && project.product = "demo" && project.targets = [] && project.exports = []);
  D.encode_declaration project

let read_limits good =
  let tiny text = Evaluator.interpret widget_registry ~now:Sys.time ~read:(reader ~chunk:1 text) time memory
                  |> D.encode_declaration in
  let bytes = project good "ok" in
  assert (tiny (source good) = bytes);
  assert (tiny (source ("\xe2\x80\x83" ^ good ^ " ; caf\xc3\xa9")) = bytes);
  (match tiny (source (good ^ " ; \xc3(")) with
   | exception Budget.Error ("syntax", "the build file is not UTF-8", Some {line = 2; column = 35}) -> ()
   | _ -> failwith "expected a syntax error for invalid UTF-8 split between reads");

  let limit = 65_536 in
  let delivered = ref 0 in
  let read buf pos len =
    let n = min len (4 * limit - !delivered) in
    Bytes.fill buf pos n ' ';
    delivered := !delivered + n;
    n
  in
  (match Evaluator.interpret widget_registry ~now:Sys.time ~read time (Some (float limit)) with
   | exception Budget.Error ("memory-limit", _, None) -> assert (0 < !delivered && !delivered <= limit + 1)
   | _ -> failwith "expected a memory limit while reading an oversized source");

  let calls = ref 0 in
  let now = ref 0. in
  let slow = reader ~chunk:1 (source good) in
  let read buf pos len =
    incr calls;
    now := !now +. 0.3;
    slow buf pos len
  in
  (match Evaluator.interpret widget_registry ~now:(fun () -> !now) ~read (Some 250.) memory with
   | exception Budget.Error ("time-limit", _, None) -> assert (!calls = 1)
   | _ -> failwith "expected a time limit after the first slow read");
  assert (project good "ok" = bytes)

let diagnostics () =
  let at line col code text = expect ~position:(Some (line, col)) code (source text) time memory in
  at 3 10 "syntax" "; comment before an unterminated string\n(project \"unfinished";
  at 3 17 "prohibited" "(project \"p\" #:product \"demo\")\n  (if #f (list (forbidden)) #t)";
  at 4 3 "invalid" "(project \"p\" #:product \"demo\")\n(widget \"x\"\n  #:unknown null)";
  at 4 3 "invalid" "(project \"p\" #:product \"demo\")\n(widget \"x\" #:mode \"fast\"\n  #:mode \"slow\")";
  at 3 3 "runtime" "(project \"p\" #:product \"demo\")\n  (length (glob \"*.rs\"))";
  at 2 15 "runtime" "(define (f x) (car x))\n(f null)";
  at 2 10 "prohibited" "\"é🙂\" forbidden";
  at 4 14 "prohibited" " ; line comment\n#| multi\n #| é |# |# forbidden";
  at 3 4 "syntax" "; a line\n   #| unclosed";
  at 2 4 "syntax" "é \xff";
  at 3 1 "invalid" "; no project\n"

let fields = let open D in [
  "tags", {|'("a" "z")|}, Items [Str "a"; Str "z"];
  "steps", {|'("z" "a" "z")|}, Items [Str "z"; Str "a"; Str "z"];
  "root", {|"src/main.txt"|}, Scalar (Str "src/main.txt");
  "mode", {|"fast"|}, Scalar (Str "fast");
  "sources", {|(list "src/main.txt" (glob "src/*.txt"))|},
    Items [Str "src/main.txt"; Pattern "src/*.txt"];
  "deps", {|'("widgets:z" ":a")|}, Items [Str "widgets:z"; Str ":a"];
]

let widget_target ?(name = "one") fields =
  let keywords = List.map (fun (key, value, _) -> "#:" ^ key ^ " " ^ value) fields in
  Printf.sprintf "(widget %S %s)" name (String.concat " " keywords)

let widget fields = source ("(project \"widgets\" #:product \"demo\")\n" ^ widget_target fields)

let schema_codec () =
  let ticks = ref 0 in
  let tick () = incr ticks in
  let input = ("tags", {|'("z" "a")|}, D.Items [Str "z"; Str "a"]) ::
              List.filter (fun (key, _, _) -> key <> "tags") fields in
  let target = ok (D.validate ~tick widget_registry ~rule:"widget" ~name:"one"
      (List.map (fun (key, _, raw) -> key, raw) input)) in
  assert (!ticks > List.length fields);
  let project = interpret (widget input) time memory in
  assert (project = ok (D.project ~tick ~name:"widgets" ~product:"demo" ~exports:[] [target]));
  assert (D.rule target = "widget" && D.name target = "one");
  assert (D.get target tags = Some ["a"; "z"]);
  assert (D.get target steps = Some ["z"; "a"; "z"]);
  assert (D.get target mode = Some "fast");
  assert (D.get target root = Some "src/main.txt");
  assert (D.get target sources = Some [Path "src/main.txt"; Glob "src/*.txt"]);
  assert (D.get target deps = Some [Qualified ("widgets", "z"); Local "a"]);
  assert (D.get target (D.field "tags" Sources) = None);
  let bytes = D.encode_declaration project in
  assert (D.decode_declaration widget_registry bytes = Ok project);
  assert (D.encode_declaration (interpret (widget (List.rev fields)) time memory) = bytes);
  let bundle = ok (D.encode_bundle ["widgets", project; "", project]) in
  assert (D.decode_bundle widget_registry bundle = Ok ["", project; "widgets", project]);
  print_endline "PASS widget evaluation, typed access, canonical normalization and bundle round trip without a backend"

(* Build unvalidated wire fixtures independently of the production encoder.
   The production encoder cannot construct a malformed declaration. *)
let wire_bundle ?(exports = []) fields =
  let open D in
  let u32 b n = Buffer.add_int32_le b (Int32.of_int n) in
  let str b s = u32 b (String.length s); Buffer.add_string b s in
  let list b item xs = u32 b (List.length xs); List.iter (item b) xs in
  let scalar b = function
    | Str s -> Buffer.add_char b '\001'; str b s
    | Atom s -> Buffer.add_char b '\002'; str b s
    | Pattern s -> Buffer.add_char b '\003'; str b s
    | Other _ -> failwith "no wire representation for an unobservable DSL value"
  in
  let field b (key, _, raw) =
    str b key;
    match raw with
    | Scalar value -> scalar b value
    | Items xs -> Buffer.add_char b '\004'; list b scalar xs
  in
  let set = Buffer.create 256 in
  Buffer.add_string set "HBLD\001\004";
  str set "widgets";
  str set "demo";
  u32 set 1;
  str set "widget";
  str set "one";
  list set field fields;
  list set (fun b (target, tag) -> str b target; Buffer.add_uint8 b tag) exports;
  let bundle = Buffer.create 256 in
  Buffer.add_string bundle "HBLD\002\004";
  u32 bundle 1;
  str bundle "";
  str bundle (Buffer.contents set);
  Buffer.contents bundle

let reject_both () =
  let open D in
  let without field = List.filter (fun (key, _, _) -> key <> field) fields in
  let with_field field dsl raw = (field, dsl, raw) :: without field in
  let canonical fields = List.stable_sort (fun (a, _, _) (b, _, _) -> String.compare a b) fields in
  let cases = [
    "visibility", Unknown_field, with_field "visibility" "'public" (Scalar (Atom "public"));
    "toolchain", Unknown_field, with_field "toolchain" "'rust" (Scalar (Atom "rust"));
    "platform", Unknown_field, with_field "platform" {|"example"|} (Scalar (Str "example"));
    "mode", Missing_field, without "mode";
    "unknown", Unknown_field, ("unknown", {|"value"|}, Scalar (Str "value")) :: fields;
    "mode", Duplicate_field, ("mode", {|"slow"|}, Scalar (Str "slow")) :: fields;
    "mode", Wrong_type, with_field "mode" "'fast" (Scalar (Atom "fast"));
    "tags", Duplicate_item, with_field "tags" {|'("a" "a")|} (Items [Str "a"; Str "a"]);
    "root", Misplaced_glob, with_field "root" {|(glob "src/*.txt")|} (Scalar (Pattern "src/*.txt"));
    "tags", Misplaced_glob, with_field "tags" {|(list "a" (glob "*.txt"))|} (Items [Str "a"; Pattern "*.txt"]);
    "mode", Invalid_value, with_field "mode" {|"medium"|} (Scalar (Str "medium"));
    "root", Invalid_value, with_field "root" {|"src/../main.txt"|} (Scalar (Str "src/../main.txt"));
    "tags", Invalid_value,
      with_field "tags" "'(\"a\xe2\x80\x83z\")" (Items [Str "a\xe2\x80\x83z"]);
  ] in
  List.iter (fun (key, expected, fields) ->
      match decode_bundle widget_registry (wire_bundle (canonical fields)) with
      | Error {category; field = Some field; message} when category = expected && field = key ->
          let prefix = "build.sexp: " in
          assert (String.starts_with ~prefix message);
          let message = String.sub message (String.length prefix) (String.length message - String.length prefix) in
          let code = if category = Misplaced_glob then "runtime" else "invalid" in
          expect ~message code (widget fields) time memory
      | Error {message; _} -> failwith ("unexpected wire error: " ^ message)
      | Ok _ -> failwith ("bundle accepted a malformed #:" ^ key)) cases;
  let project = interpret (widget fields) time memory in
  let bytes = wire_bundle (canonical fields) in
  assert (encode_bundle ["", project] = Ok bytes);
  let reject category bytes =
    match decode_bundle widget_registry bytes with
    | Error error when error.category = category -> ()
    | _ -> failwith "expected a malformed or non-canonical bundle"
  in
  reject Non_canonical (wire_bundle fields);
  reject Non_canonical (wire_bundle (canonical (with_field "tags" "" (Items [Str "z"; Str "a"]))));
  reject Malformed_wire (bytes ^ "trailing");
  reject Malformed_wire (String.sub bytes 0 (String.length bytes - 1));
  reject Malformed_wire ("HBLD\002\003" ^ String.sub bytes 6 (String.length bytes - 6));
  reject Malformed_wire (wire_bundle ~exports:["one", 0] (canonical fields));
  reject Non_canonical (wire_bundle ~exports:["one", 1; "one", 2] (canonical fields));
  reject Unknown_target (wire_bundle ~exports:["missing", 2] (canonical fields));
  let exported = interpret (widget fields ^ {|(export #:target ":one" #:visibility 'public)|}) time memory in
  assert (encode_bundle ["", exported] = Ok (wire_bundle ~exports:["one", 2] (canonical fields)));
  print_endline "PASS declaration errors match DSL and bundle paths, including Unicode whitespace"

let products_and_exports () =
  let project = {|(project "widgets" #:product "build")|} in
  let expect code forms = expect code (source forms) time memory in
  expect "invalid" {|(project "widgets")|};
  expect "invalid" {|(project "widgets" #:product "Not-valid")|};
  expect "invalid" {|(project "widgets" #:product 'build)|};
  expect "invalid" {|(project "Uppercase" #:product "build")|};
  expect "invalid" {|(project "widgets" #:product "build" #:product "build")|};
  expect "invalid" {|(export #:target ":one" #:visibility 'public) (project "widgets" #:product "build")|};
  expect "prohibited" (project ^ {|(alias "one" #:target ":one")|});
  List.iter (fun export -> expect "invalid" (project ^ export))
    [{|(export #:target ":one")|}; {|(export #:visibility 'public)|};
     {|(export "renamed" #:target ":one" #:visibility 'public)|};
     {|(export #:target "widgets:one" #:visibility 'public)|};
     {|(export #:target ":Invalid" #:visibility 'public)|};
     {|(export #:target ":one" #:visibility 'project)|};
     {|(export #:target ":one" #:visibility "public")|};
     {|(export #:target ":one" #:target ":two" #:visibility 'public)|};
     {|(export #:target ":one" #:visibility 'public #:visibility 'product)|};
     {|(export #:target ":one" #:visibility 'public #:extra #f)|}];
  let target_form = widget_target fields in
  let another = widget_target ~name:"another" fields in
  let public = {|(export #:target ":one" #:visibility 'public)|}
  and product = {|(export #:visibility 'product #:target ":another")|} in
  let first = interpret (source (project ^ target_form ^ another ^ public ^ product)) time memory in
  let second = interpret (source (project ^ product ^ public ^ another ^ target_form)) time memory in
  assert (first.exports = ["another", D.Product; "one", D.Public] && first = second);
  assert (D.decode_declaration widget_registry (D.encode_declaration first) = Ok second);
  expect "graph" (project ^ target_form ^ product);
  expect "graph" (project ^ target_form ^ public ^ public);
  expect "graph" (project ^ target_form ^ target_form);
  print_endline "PASS explicit products and exports, duplicate and unknown targets, and canonical round trip"

let () =
  schema_codec ();
  reject_both ();
  products_and_exports ();
  let good = {|(project "ok" #:product "demo")|} in
  expect ~position:None "limit-missing" "not even read" None memory;
  expect ~position:None "limit-missing" "not even read" time None;
  expect ~position:None "invalid" (source good) (Some 0.) memory;
  expect "invalid" (source good) time (Some (-1.));
  expect "time-limit" (source (good ^ "\n(define (spin) (spin)) (spin)")) (Some 1500.) memory;
  (* Each tail call retains one new pair. Give this finite amount of growth
     headroom under load without changing the memory ceiling or the expected code. *)
  expect "memory-limit" (source (good ^ "\n(define (grow x) (grow (cons x x))) (grow null)"))
    (Some 600_000.) (Some (32. *. 1024. *. 1024.));
  assert (project good "ok" = "HBLD\001\004\002\000\000\000ok\004\000\000\000demo\000\000\000\000\000\000\000\000");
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
  expect "syntax" "(build-language 1)\n(project \"store\")" time memory;
  expect "syntax" "(build-language 2)\n(project \"store\")" time memory;
  expect "syntax" "(build-language 3) \n(project \"store\")" time memory;
  List.iter (fun text -> expect "runtime" (source text) time memory)
    [{|(length (glob "*.rs"))|}; {|(map (lambda (x) x) (glob "*.rs"))|};
     {|(equal? (list (glob "a")) (list (glob "b")))|}; {|(if (glob "*.rs") 1 2)|};
     {|(glob "*.rs")|}; {|(list (glob "*.rs"))|}; {|(project (glob "a"))|};
     "(car null)"];
  List.iter (fun text -> expect "invalid" (source text) time memory)
    [""; {|(project "a" #:product "demo") (project "b" #:product "demo")|};
     {|(glob "a**")|}; {|(glob "a?[b]{c}")|}; {|(glob "a//b")|}; {|(glob "a/../b")|};
    ];
  ignore (project {|(define (f n) (if (= n 0) "ok" (f (- n 1)))) (project (f 3) #:product "demo")|} "ok");
  ignore (project {|(project #:product "demo" (cond ("o" => (lambda (x) (string-append x "k")))))|} "ok");
  ignore (project {|; line
    #| outer #| inner |# outer |#
    #;(prohibited-error)
    (let* ((tail (cons 'k 'z)) (f (lambda xs (car xs))))
      (project #:product "demo" (string-append "o" (symbol->string (f (car (cdr `(a ,(car tail)))))))))|} "ok");
  ignore (project {|(define (id x) x)
    (define (plus a b) (+ a b))
    (letrec ((odd? (lambda (n) (if (= n 0) #f (even? (- n 1)))))
             (even? (lambda (n) (if (= n 0) #t (odd? (- n 1))))))
      (project #:product "demo" (string-append "p" (number->string
        (foldl plus 0 (map id (filter even? '(1 2 3 4))))))))|} "p6");
  ignore (project {|(project #:product "demo" (let loop ((n 3)) (if (< 0 n) (loop (- n 1)) "ok")))|} "ok");
  ignore (project {|(project #:product "demo" (if (string=? "\"\\\n\t" (string-append "\"" "\\" "\n" "\t")) "ok" "bad"))|} "ok");
  ignore (project {|(project #:product "demo" (if (and (< 2/5 1/2) (not #f) (or #f #t)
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
  print_endline "PASS interpreter syntax, bounded reads, located diagnostics, limit recovery and computation"
