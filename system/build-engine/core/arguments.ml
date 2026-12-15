open Common

type command = Build | Evaluate | Plan | Affected | Store_create
type fault = Watch_loss of int | Index_kill of string * int
type args = {
  command : command;
  options : string Map.t;
  labels : string list;
  assumptions : Action.file list Map.t;
  faults : fault list;
}

let usage text = fail "usage" "%s" text
let must_be_new p = if Option.is_some (stat_opt p) then usage (p ^ " already exists")

let parse argv =
  let command, required, optional, args = match argv with
    | "build" :: rest -> Build, ["workspace"; "store"; "index"; "scratch"; "trace"; "out"], ["declarations"; "product"], rest
    | "evaluate" :: rest -> Evaluate, ["workspace"; "emit"], [], rest
    | "plan" :: rest -> Plan, ["workspace"; "scratch"; "emit-actions"], ["declarations"; "product"], rest
    | "affected" :: rest -> Affected, ["base"; "head"], ["product"], rest
    | "store-create" :: rest -> Store_create, ["store"; "layout-version"; "algorithm"; "encoding"], [], rest
    | _ -> usage "expected build, evaluate, plan, affected or store-create"
  in
  let required = if command = Store_create then required else "config" :: required in
  let path_option key = not (List.mem key ["layout-version"; "algorithm"; "encoding"; "product"]) in
  let count s =
    match int_of_string_opt s with Some n when decimal s && n > 0 -> n | _ -> usage "invalid fault count"
  in
  let fault s =
    match String.split_on_char '=' s with
    | ["watch-loss-after-request"; n] -> Watch_loss (count n)
    | ["index-kill"; spec] ->
        (match String.split_on_char ':' spec with
         | [("written" | "synced" | "renamed") as step; n] -> Index_kill (step, count n)
         | _ -> usage "invalid index fault")
    | _ -> usage "unknown test fault"
  in
  let rec loop opts labels assumptions faults = function
    | [] ->
        List.iter (fun opt -> if not (Map.mem opt opts) then usage ("missing --" ^ opt)) required;
        if (command = Build || command = Plan) && labels = [] && not (Map.mem "product" opts) then
          usage "expected a target label or --product";
        {command; options = opts; labels = List.rev labels; assumptions; faults}
    | "--test-fault" :: s :: rest when command = Build ->
        let value = fault s in
        if List.mem value faults then usage "duplicate test fault";
        loop opts labels assumptions (value :: faults) rest
    | "--assume-output" :: label :: name :: flag :: reference :: rest when command = Plan ->
        if Option.is_none (Common.label label) || not (Formats.output_name name) then usage "invalid assumed output";
        let executable = match flag with "0" -> false | "1" -> true | _ -> usage "invalid executable flag" in
        let reference = match Cas_ref.of_text reference with
          | Some reference -> reference
          | None -> usage "invalid output reference"
        in
        let items = Option.value ~default:[] (Map.find_opt label assumptions) in
        if List.exists (fun (n, _, _) -> n = name) items then usage "duplicate assumed output";
        loop opts labels (Map.add label ((name, executable, reference) :: items) assumptions) faults rest
    | option :: value :: rest when String.starts_with ~prefix:"--" option ->
        let key = String.sub option 2 (String.length option - 2) in
        if not (List.mem key required || List.mem key optional) || Map.mem key opts then
          usage ("unknown or duplicate option " ^ option);
        if String.starts_with ~prefix:"--" value then usage ("missing value for " ^ option);
        if path_option key && not (absolute value) then usage ("expected absolute path for " ^ option);
        if key = "product" && not (Lexical.name value) then usage "invalid product name";
        loop (Map.add key value opts) labels assumptions faults rest
    | label :: rest when (command = Build || command = Plan) && Option.is_some (Common.label label) ->
        loop opts (label :: labels) assumptions faults rest
    | value :: _ -> usage ("unexpected argument " ^ value)
  in
  loop Map.empty [] Map.empty [] args

let layout_version text =
  match Int64.of_string_opt text with
  | Some n when decimal text && n <= 0xffff_ffffL -> Int64.to_int32 n
  | _ -> usage "--layout-version must be an unsigned 32-bit decimal integer"
