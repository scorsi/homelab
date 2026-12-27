open Common

type command = Build | Artifacts | Evaluate | Summarize | Plan | Affected | Affected_summaries | Describe | Store_create
type args = {
  command : command;
  options : string Map.t;
  consumer : Graph.consumer option;
  labels : string list;
  assumptions : Action.file list Map.t;
  reports : Cas_ref.blob Map.t Map.t;
  faults : Build_command.fault list;
}

let usage text = fail "usage" "%s" text

(* An option is never the value of another, so the options tell which form is meant. The options of
   the other form are then unknown ones. *)
let compares_summaries = List.exists (fun arg -> arg = "--base-summary" || arg = "--head-summary")

let consumer_options = [
  "consumer", (fun name -> Graph.Project_consumer name);
  "system-consumer", (fun name -> Graph.System_consumer name);
  "outside-consumer", (fun name -> Graph.Outside_consumer name);
]

let parse argv =
  let command, required, optional, args = match argv with
    | "build" :: rest -> Build, ["workspace"; "store"; "index"; "scratch"; "trace"; "out"], ["declarations"; "product"], rest
    | "artifacts" :: rest ->
        Artifacts, ["workspace"; "store"; "index"; "scratch"; "trace"; "emit"],
        List.map fst consumer_options, rest
    | "evaluate" :: rest -> Evaluate, ["workspace"; "emit"], [], rest
    | "summarize" :: rest -> Summarize, ["workspace"; "emit"], ["declarations"], rest
    | "plan" :: rest -> Plan, ["workspace"; "scratch"; "emit-actions"], ["declarations"; "product"; "store"], rest
    | "affected" :: rest when compares_summaries rest ->
        Affected_summaries, ["base-summary"; "head-summary"], ["product"], rest
    | "affected" :: rest -> Affected, ["base"; "head"], ["product"], rest
    | "describe" :: rest -> Describe, ["workspace"], [], rest
    | "store-create" :: rest -> Store_create, ["store"; "layout-version"; "algorithm"; "encoding"], [], rest
    | _ -> usage "expected build, artifacts, evaluate, summarize, plan, affected, describe or store-create"
  in
  let required = match command with
    | Store_create | Affected_summaries -> required
    | Build | Artifacts | Evaluate | Summarize | Plan | Affected | Describe -> "config" :: required in
  let path_option key =
    not (List.mem key ["layout-version"; "algorithm"; "encoding"; "product"] ||
         List.mem_assoc key consumer_options) in
  let count s =
    match int_of_string_opt s with Some n when decimal s && n > 0 -> n | _ -> usage "invalid fault count"
  in
  let fault s =
    match String.split_on_char '=' s with
    | ["watch-loss-after-request"; n] -> Build_command.Watch_loss (count n)
    | ["index-kill"; spec] ->
        (match String.split_on_char ':' spec with
         | [("written" | "synced" | "renamed") as step; n] -> Build_command.Index_kill (step, count n)
         | _ -> usage "invalid index fault")
    | _ -> usage "unknown test fault"
  in
  let rec loop opts labels assumptions reports faults = function
    | [] ->
        List.iter (fun opt -> if not (Map.mem opt opts) then usage ("missing --" ^ opt)) required;
        let consumer =
          match command with
          | Artifacts ->
              (match List.filter_map (fun (key, make) -> Option.map make (Map.find_opt key opts))
                       consumer_options with
               | [consumer] -> Some consumer
               | _ -> usage "one consumer is required")
          | _ -> None in
        if (command = Build || command = Plan) && labels = [] && not (Map.mem "product" opts) then
          usage "expected a target label or --product";
        if command = Artifacts && labels = [] then usage "expected a target label";
        if command = Plan && Map.mem "store" opts <> (not (Map.is_empty reports)) then
          usage "--store and --assume-report must be used together in plan";
        {command; options = opts; consumer; labels = List.rev labels; assumptions; reports; faults}
    | "--test-fault" :: s :: rest when command = Build ->
        let value = fault s in
        if List.mem value faults then usage "duplicate test fault";
        loop opts labels assumptions reports (value :: faults) rest
    | "--assume-output" :: label :: name :: flag :: reference :: rest when command = Plan ->
        if Option.is_none (Common.label label) || not (Formats.output_name name) then usage "invalid assumed output";
        let executable = match flag with "0" -> false | "1" -> true | _ -> usage "invalid executable flag" in
        let reference = match Cas_ref.of_text reference with
          | Some reference -> reference
          | None -> usage "invalid output reference"
        in
        let items = Option.value ~default:[] (Map.find_opt label assumptions) in
        if List.exists (fun (n, _, _) -> n = name) items then usage "duplicate assumed output";
        loop opts labels (Map.add label ((name, executable, reference) :: items) assumptions) reports faults rest
    | "--assume-report" :: label :: id :: reference :: rest when command = Plan ->
        if Option.is_none (Common.label label) || not (Lexical.name id) then usage "invalid assumed report";
        let reference = match Cas_ref.of_text reference with
          | Some reference -> reference
          | None -> usage "invalid report reference" in
        let items = Option.value ~default:Map.empty (Map.find_opt label reports) in
        if Map.mem id items then usage "duplicate assumed report";
        let reports = Map.add label (Map.add id reference items) reports in
        loop opts labels assumptions reports faults rest
    | option :: value :: rest when String.starts_with ~prefix:"--" option ->
        let key = String.sub option 2 (String.length option - 2) in
        if not (List.mem key required || List.mem key optional) || Map.mem key opts then
          usage ("unknown or duplicate option " ^ option);
        if String.starts_with ~prefix:"--" value then usage ("missing value for " ^ option);
        if path_option key && not (absolute value) then usage ("expected absolute path for " ^ option);
        if key = "product" && not (Lexical.name value) then usage "invalid product name";
        if List.mem_assoc key consumer_options && not (Lexical.name value) then usage "invalid consumer name";
        loop (Map.add key value opts) labels assumptions reports faults rest
    | label :: rest when List.mem command [Build; Artifacts; Plan] && Option.is_some (Common.label label) ->
        loop opts (label :: labels) assumptions reports faults rest
    | value :: _ -> usage ("unexpected argument " ^ value)
  in
  loop Map.empty [] Map.empty Map.empty [] args

let layout_version text =
  match Int64.of_string_opt text with
  | Some n when decimal text && n <= 0xffff_ffffL -> Int64.to_int32 n
  | _ -> usage "--layout-version must be an unsigned 32-bit decimal integer"
