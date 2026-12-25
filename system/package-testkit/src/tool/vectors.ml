(* The verb [vectors]: the known-answer vectors of package-manager/docs/formats.md, first what
   each one is made of, then the code that encodes it. *)

open Layout

(* The fixtures. *)

type fixture_tree = (string * fixture_content) list

and fixture_content =
  | Plain of string  (* a file, by its bytes *)
  | Program of string  (* an executable file *)
  | Within of fixture_tree

type fixture_reference =
  | Tree_of of fixture_tree
  | Node_of of string  (* the node of the accepted vector of that name *)

type value = Package of package | Candidate of candidate

type place = Start | Commands | Artifacts  (* an offset of a payload: where a field starts *)

type change =
  | Take of place * int  (* what precedes the place, then that many bytes *)
  | Cut of int  (* without the last bytes *)
  | Overwrite of place * int * string  (* the bytes that far after the place replaced *)
  | Append of string
  | List_files of (string * bool * requirement list) list
      (* the former layout: the files of the package before its commands, each with its
         executable flag *)

type decoder = For_package | For_candidate

type vector =
  | Accepted of value * fixture_reference list
  | Refused of value * string  (* the message *)
  | Changed of change * value * string
  | Given_to of decoder * value * string  (* a decoder that is not the one of the value *)

let platform = "x86_64-unknown-linux-gnu"

(* The trees. *)
let tree_one = [ ("hlab-one", Program "a") ]
let tree_two = [ ("hlab-one", Program "a"); ("hlab-two", Program "a") ]
let tree_bin = [ ("bin", Within tree_one) ]
let tree_data = [ ("donn\xc3\xa9es", Within tree_one) ]

let tree_five =
  [ ("hlab-build", Program "a"); ("hlab-build-real", Plain "b");
    ("ld-linux-x86-64.so.2", Program "a"); ("libc.so.6", Plain "b"); ("libm.so.6", Plain "b") ]

let tree_cased_commands =
  [ ("A", Within [ ("hlab-z", Program "a") ]); ("a", Within [ ("hlab-a", Program "b") ]) ]

let tree_cased_artifacts = [ ("A", Plain "a"); ("a", Plain "b") ]

(* The packages. *)
let empty =
  { name = "kit:empty"; origin = 1; platform; requires = []; commands = []; artifacts = [] }

let one = { empty with name = "kit:one"; commands = [ "hlab-one" ] }
let nested = { empty with name = "kit:nested"; commands = [ "bin/hlab-one" ] }
let pair = { empty with name = "kit:pair"; commands = [ "hlab-one"; "hlab-two" ] }
let top = { empty with name = "kit:top"; requires = [ "kit:empty"; "kit:nested" ] }
let shell = Capability ("posix-shell", "/bin/sh")
let certificates = Capability ("tls-roots", "/etc/ssl/certs")

let siblings =
  [ Beside "ld-linux-x86-64.so.2"; Beside "libc.so.6"; Beside "libm.so.6" ]

let launcher_needs = (Beside "hlab-build-real" :: siblings) @ [ shell ]

let distribution =
  { empty with
    name = "build-cli:hlab-build"; commands = [ "hlab-build" ];
    artifacts = [ ("hlab-build", launcher_needs) ] }

let launcher_artifact = ("hlab-build", [ Beside "libc.so.6" ])
let real_artifact = ("hlab-build-real", [ Beside "libm.so.6"; certificates ])

let several =
  { empty with
    name = "kit:several"; commands = [ "hlab-build" ];
    artifacts = [ launcher_artifact; real_artifact ] }

let capabilities =
  { one with
    name = "kit:caps";
    artifacts =
      [ ("hlab-one", [ shell; Capability ("posix-shell", "/usr/bin/sh"); certificates ]) ] }

let data_path = "donn\xc3\xa9es/hlab-one"

let data =
  { empty with
    name = "kit:data"; commands = [ data_path ]; artifacts = [ (data_path, [ shell ]) ] }

(* The two pairs of vectors on the order of paths: `A`, 41, comes before `a`, 61, although
   `hlab-z` comes after `hlab-a`. Their trees are TREE-CASED-COMMANDS and TREE-CASED-ARTIFACTS of
   the document. *)
let cased_commands =
  { empty with name = "kit:cased-commands"; commands = [ "A/hlab-z"; "a/hlab-a" ] }

let cased_a = ("A", [ Beside "a" ])
let cased_b = ("a", [ shell ])
let cased_artifacts = { empty with name = "kit:cased-artifacts"; artifacts = [ cased_a; cased_b ] }

(* The candidates. *)
let candidate_one =
  { platform; revision = "0123456789abcdef0123456789abcdef01234567";
    packages = [ "build-cli:hlab-build" ] }

let candidate_two = { platform; revision = "r1"; packages = [ "kit:one"; "kit:top" ] }

(* A refused package that is the distribution but for its commands, for the path of its
   artifact, or for what its artifact requires. *)
let commands commands = Package { distribution with commands }
let artifact path = Package { distribution with artifacts = [ (path, launcher_needs) ] }
let needs needs = Package { distribution with artifacts = [ ("hlab-build", needs) ] }

let not_a_payload = "not a package manager payload"
let requires_order = "required packages are not in canonical order"
let commands_order = "commands are not in canonical order"
let artifacts_order = "artifacts are not in canonical order"
let requirements_order = "requirements of hlab-build are not in canonical order"

let vectors =
  [ "package-empty", Accepted (Package empty, [ Tree_of [] ]);
    "package-one", Accepted (Package one, [ Tree_of tree_one ]);
    "package-directory", Accepted (Package nested, [ Tree_of tree_bin ]);
    "package-commands", Accepted (Package pair, [ Tree_of tree_two ]);
    "package-distribution", Accepted (Package distribution, [ Tree_of tree_five ]);
    "package-artifacts", Accepted (Package several, [ Tree_of tree_five ]);
    "package-requires",
    Accepted
      (Package top, [ Tree_of tree_one; Node_of "package-empty"; Node_of "package-directory" ]);
    "package-platform",
    Accepted
      (Package { one with platform = "aarch64-unknown-linux-gnu" }, [ Tree_of tree_one ]);
    "package-capabilities", Accepted (Package capabilities, [ Tree_of tree_one ]);
    "package-utf8", Accepted (Package data, [ Tree_of tree_data ]);
    "package-command-case-order",
    Accepted (Package cased_commands, [ Tree_of tree_cased_commands ]);
    "package-artifact-case-order",
    Accepted (Package cased_artifacts, [ Tree_of tree_cased_artifacts ]);
    "candidate-one", Accepted (Candidate candidate_one, [ Node_of "package-distribution" ]);
    "candidate-two",
    Accepted (Candidate candidate_two, [ Node_of "package-one"; Node_of "package-requires" ]);
    "candidate-revision",
    Accepted
      (Candidate { candidate_one with revision = "!~" }, [ Node_of "package-distribution" ]);

    "refused-empty", Changed (Take (Start, 0), Package distribution, not_a_payload);
    "refused-magic", Changed (Overwrite (Start, 0, "\x58"), Package distribution, not_a_payload);
    "refused-kind",
    Changed (Overwrite (Start, 4, "\x02"), Package distribution, "kind 2 is not a package");
    "refused-version",
    Changed
      (Overwrite (Start, 5, "\x02"), Package distribution, "unknown package format version 2");
    "refused-version-zero",
    Changed
      (Overwrite (Start, 5, "\x00"), Package distribution, "unknown package format version 0");
    "refused-header-only", Changed (Take (Start, 6), Package distribution, "truncated name");
    "refused-truncated-commands",
    Changed (Take (Commands, 3), Package distribution, "truncated commands");
    "refused-truncated-artifacts", Changed (Cut 1, Package distribution, "truncated artifacts");
    "refused-count",
    Changed
      (Overwrite (Artifacts, 0, "\xff\xff\xff\xff"), Package distribution, "truncated artifacts");
    (* After the count of artifacts and the path "hlab-build" with its length: 4 + 4 + 10. *)
    "refused-requirement-count",
    Changed
      (Overwrite (Artifacts, 18, "\xff\xff\xff\xff"), Package distribution, "truncated artifacts");
    "refused-utf8",
    Refused
      (Package { distribution with name = "build-cli:hlab-buil\xff" }, "invalid UTF-8 in name");
    "refused-name",
    Refused (Package { distribution with name = "hlab-build" }, "invalid package name");
    "refused-fetch",
    Refused (Package { distribution with origin = 2 }, "origin fetch is not implemented");
    "refused-origin", Refused (Package { distribution with origin = 0 }, "unknown origin 0");
    "refused-platform",
    Refused (Package { distribution with platform = "x86 64" }, "invalid platform");
    "refused-requires-order",
    Refused (Package { top with requires = [ "kit:nested"; "kit:empty" ] }, requires_order);
    "refused-requires-twice",
    Refused (Package { top with requires = [ "kit:empty"; "kit:empty" ] }, requires_order);
    "refused-requires-self",
    Refused (Package { top with requires = [ "kit:top" ] }, "a package requires itself");
    "refused-command-path", Refused (commands [ "./hlab-build" ], "invalid command path");
    "refused-command-absolute", Refused (commands [ "/hlab-build" ], "invalid command path");
    "refused-command-utf8", Refused (commands [ "hlab-buil\xff" ], "invalid UTF-8 in commands");
    "refused-command-prefix",
    Refused
      (commands [ "ld-linux-x86-64.so.2" ],
       "command ld-linux-x86-64.so.2 of a built package does not start with hlab-");
    "refused-command-name",
    Refused (Package { one with commands = [ "hlab-" ] }, "invalid command name hlab-");
    "refused-command-order",
    Refused (Package { pair with commands = [ "hlab-two"; "hlab-one" ] }, commands_order);
    "refused-command-case-order",
    Refused
      (Package { cased_commands with commands = [ "a/hlab-a"; "A/hlab-z" ] }, commands_order);
    "refused-command-same",
    Refused (Package { pair with commands = [ "hlab-one"; "hlab-one" ] }, commands_order);
    "refused-command-twice",
    Refused
      (Package { nested with commands = [ "bin/hlab-one"; "hlab-one" ] },
       "command hlab-one is named twice");
    "refused-artifact-path", Refused (artifact "lib/../hlab-build", "invalid artifact path");
    "refused-artifact-absolute", Refused (artifact "/hlab-build", "invalid artifact path");
    "refused-artifact-order",
    Refused
      (Package { several with artifacts = [ real_artifact; launcher_artifact ] }, artifacts_order);
    "refused-artifact-case-order",
    Refused (Package { cased_artifacts with artifacts = [ cased_b; cased_a ] }, artifacts_order);
    "refused-artifact-twice",
    Refused
      (Package
         { several with artifacts = [ launcher_artifact; launcher_artifact; real_artifact ] },
       artifacts_order);
    "refused-artifact-empty", Refused (needs [], "hlab-build states no requirement");
    "refused-requirement-tag",
    Refused
      (needs ((Tagged (3, "hlab-build-real") :: siblings) @ [ shell ]),
       "unknown requirement tag 3");
    "refused-beside-name",
    Refused (needs ((Beside "a/b" :: siblings) @ [ shell ]), "invalid beside name");
    "refused-beside-self",
    Refused
      (needs ((Beside "hlab-build" :: siblings) @ [ shell ]),
       "hlab-build requires itself beside it");
    "refused-capability-name",
    Refused
      (needs ((Beside "hlab-build-real" :: siblings) @ [ Capability ("Posix", "/bin/sh") ]),
       "invalid capability name");
    "refused-capability-path",
    Refused
      (needs ((Beside "hlab-build-real" :: siblings) @ [ Capability ("posix-shell", "bin/sh") ]),
       "invalid capability path");
    "refused-requirement-order",
    Refused (needs (shell :: Beside "hlab-build-real" :: siblings), requirements_order);
    "refused-requirement-twice",
    Refused (needs (Beside "hlab-build-real" :: launcher_needs), requirements_order);
    "refused-file-list",
    Changed
      (List_files
         [ ("hlab-build", true, launcher_needs); ("hlab-build-real", false, []);
           ("ld-linux-x86-64.so.2", true, []); ("libc.so.6", false, []);
           ("libm.so.6", false, []) ],
       Package distribution, "truncated commands");
    "refused-trailing", Changed (Append "\x00", Package distribution, "trailing bytes");

    "refused-candidate-kind",
    Changed (Overwrite (Start, 4, "\x01"), Candidate candidate_two, "kind 1 is not a candidate");
    "refused-candidate-version",
    Changed
      (Overwrite (Start, 5, "\x00"), Candidate candidate_two,
       "unknown candidate format version 0");
    "refused-candidate-platform",
    Refused (Candidate { candidate_two with platform = "" }, "invalid platform");
    "refused-candidate-revision",
    Refused (Candidate { candidate_two with revision = "r 1" }, "invalid revision");
    "refused-candidate-revision-empty",
    Refused (Candidate { candidate_two with revision = "" }, "invalid revision");
    "refused-candidate-none",
    Refused
      (Candidate { candidate_two with packages = [] }, "a candidate names at least one package");
    "refused-candidate-name",
    Refused
      (Candidate { candidate_two with packages = [ "kit"; "kit:top" ] }, "invalid package name");
    "refused-candidate-order",
    Refused
      (Candidate { candidate_two with packages = [ "kit:top"; "kit:one" ] },
       "packages are not in canonical order");
    "refused-candidate-truncated", Changed (Cut 1, Candidate candidate_two, "truncated packages");
    "refused-candidate-trailing",
    Changed (Append "\x00", Candidate candidate_two, "trailing bytes");
    "refused-candidate-as-package",
    Given_to (For_package, Candidate candidate_two, "kind 2 is not a package") ]

(* The encoding. *)

(* What precedes the commands of a value, its commands and its artifacts. A candidate has
   neither, and no change of the table asks for them. *)
let pieces = function
  | Package package -> package_pieces ~version:1 package
  | Candidate candidate -> (candidate_payload candidate, "", "")

let payload value =
  let before, commands, artifacts = pieces value in
  before ^ commands ^ artifacts

let changed change value =
  let before, commands, artifacts = pieces value in
  let bytes = before ^ commands ^ artifacts in
  let offset = function
    | Start -> 0
    | Commands -> String.length before
    | Artifacts -> String.length before + String.length commands
  in
  match change with
  | Take (place, count) -> String.sub bytes 0 (offset place + count)
  | Cut count -> String.sub bytes 0 (String.length bytes - count)
  | Overwrite (place, distance, by) ->
      let at = offset place + distance in
      let after = at + String.length by in
      String.sub bytes 0 at ^ by ^ String.sub bytes after (String.length bytes - after)
  | Append more -> bytes ^ more
  | List_files files ->
      let file (path, executable, needs) =
        str path ^ u8 (Bool.to_int executable) ^ requirements needs
      in
      before ^ list (List.map file files) ^ commands

let rec tree_reference tool entries =
  let blob = Store_tool.reference_of tool Blob in
  let content = function
    | Plain bytes -> File (blob bytes)
    | Program bytes -> Executable (blob bytes)
    | Within entries -> Directory (tree_reference tool entries)
  in
  Store_tool.reference_of tool Tree
    (tree (List.map (fun (name, inside) -> (name, content inside)) entries))

let rec references tool =
  List.map (function
    | Tree_of entries -> tree_reference tool entries
    | Node_of name -> (
        match List.assoc name vectors with
        | Accepted (value, referenced) -> node_reference tool value referenced
        | Refused _ | Changed _ | Given_to _ -> invalid_arg name))

and node_reference tool value referenced =
  Store_tool.reference_of tool Node (node (references tool referenced) (payload value))

let decoder_of = function Package _ -> For_package | Candidate _ -> For_candidate
let decoder_name = function For_package -> "package" | For_candidate -> "candidate"

let accepted tool = function
  | name, Accepted (value, referenced) ->
      Some
        [ name; decoder_name (decoder_of value);
          String.concat " " (List.map reference_text (references tool referenced));
          hex (payload value); reference_text (node_reference tool value referenced) ]
  | _, (Refused _ | Changed _ | Given_to _) -> None

let refused (name, vector) =
  let row decoder bytes message =
    Some [ name; decoder_name decoder; (if bytes = "" then "-" else hex bytes); message ]
  in
  match vector with
  | Accepted _ -> None
  | Refused (value, message) -> row (decoder_of value) (payload value) message
  | Changed (change, value, message) -> row (decoder_of value) (changed change value) message
  | Given_to (decoder, value, message) -> row decoder (payload value) message

(* Sorted by name, which the names decide alone: each is there once. *)
let file rows =
  String.concat ""
    (List.map (fun fields -> String.concat "\t" fields ^ "\n") (List.sort compare rows))

(* Both files are made before either is written. *)
let write tool directory =
  let accepted_path = Filename.concat directory "accepted.tsv" in
  let refused_path = Filename.concat directory "refused.tsv" in
  let absent path =
    match Unix.lstat path with
    | _ -> Store_tool.failed "%s exists" path
    | exception Unix.Unix_error (ENOENT, _, _) -> ()
  in
  if (Unix.stat directory).st_kind <> S_DIR then
    Store_tool.failed "%s is not a directory" directory;
  absent accepted_path;
  absent refused_path;
  let accepted = file (List.filter_map (accepted tool) vectors) in
  let refused = file (List.filter_map refused vectors) in
  Store_tool.create_file accepted_path 0o644 accepted;
  Store_tool.create_file refused_path 0o644 refused
