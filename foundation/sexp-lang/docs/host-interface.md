# Host interface

This is the guide for writing a host of the language in OCaml. A host gives an evaluation its
limits, its modules, its native namespaces and its capabilities; the language itself has no
effect and knows no host (SEXP-LANG-ADR-0001, SEXP-LANG-ADR-0002). The `.mli` files of `src/`
are the exact signatures. Behaviour that the [language reference](language.md) specifies is
linked, not repeated.

Two programs are worked examples:

- `tests/host_test.ml`: a host with its own native interface and capability, an in-memory
  resolver, and descriptions;
- `tests/lang_test.ml`: a host that reads modules from the file system, loads them and calls
  their definitions.

| Module | Role |
|---|---|
| `Sexp_budget` | limits and cancellation |
| `Sexp_eval` | evaluations, resolver, interfaces, capabilities |
| `Sexp_kernel` | the [kernel](kernel.md) interface |
| `Sexp_value`, `Sexp_number` | values |
| `Sexp_printer` | canonical printing |
| `Sexp_reader` | the reader, with its data profile |
| `Sexp_describe` | descriptions as data |

## Budgets and limits

Every read and every evaluation works under a budget. No limit has a default.

```ocaml
let budget =
  Sexp_budget.start ~now:Sys.time ~time_ms:60_000.
    ~memory_bytes:(1024. *. 1024. *. 1024.) ~max_depth:10_000
```

- `now` is the host's clock, in seconds; the core reads no clock. The time limit runs from
  `start`. With `Sys.time`, as in the test programs, it counts processor time.
- The memory limit bounds the OCaml heap retained above its level at `start`.
- `start` raises `Invalid_argument` unless every limit is positive.
- Exhausting a limit raises `Sexp_budget.Exhausted kind`, which language code cannot catch
  ([limits](language.md#limits)).
- `Sexp_budget.cancel b ~grace_ms` asks for [cancellation](language.md#cancellation). It only
  records the request, so a signal handler or a native may call it. The first request wins.
  `Sexp_budget.cancelled` is true once a check has noticed it.

## Creating an evaluation

```ocaml
let host = { Sexp_eval.resolver; interfaces = [ Sexp_kernel.interface; journal ] }
let e = Sexp_eval.create budget ~namespace:"my.host" host
```

An evaluation is used by one thread, for one evaluation. `namespace` names its
[root namespace](language.md#the-root-namespace). `create` raises `Invalid_argument` for an
invalid root namespace name, for an interface with an invalid or repeated namespace or native
name or an empty or invalid arity list, and when the root namespace is the name of an interface.

`Sexp_eval.native_name budget name` tells whether a native may bear a name: a symbol name without
namespace that is no special form name and does not end in `#`. A host whose natives are named
by others checks their names with it before `create`.

A host that loads modules provides `Sexp_kernel.interface`
([native interfaces](language.md#native-interfaces)).

### Referring names into the root namespace

`Sexp_eval.refer e ~namespace name value` gives language code in the root namespace a value under
`name` and `namespace/name` ([reserved names](language.md#reserved-names-and-bindings)).
`Sexp_eval.native ~name f` makes a function value to refer; no arity is declared for it, so `f`
checks its arguments itself.

## Resolver

```ocaml
type found = { source : string; bytes : string; exports : Sexp_value.map }
type module_info = { name : string; attributes : Sexp_value.map; exports : Sexp_value.map }
type resolver = {
  find : string -> (found, string) result;
  visible : requirer:module_info -> required:module_info -> (unit, string) result;
}
```

- `find name` returns the module's bytes, or the reason why there is none. `source` names the
  bytes in locations. `exports` is the host's own metadata about the module; the core only hands
  it back to `visible`, with `attributes`, the attribute map of the `ns` form (the docstring
  under `:doc`).
- `visible` accepts a require or gives the reason to refuse it.
- When each is called, and for which names, is specified in
  [Resolver](language.md#resolver) and [Loading](language.md#loading).

The host chooses how a name maps to bytes. For the [standard library](library.md), the namespace
`sexp-lang.a.b` is the file `a/b.sexp` under its root ([how library modules are
found](library.md#how-library-modules-are-found)). A resolver that serves modules with the
implicit core also serves `sexp-lang.core`. `tests/lang_test.ml` searches two roots;
`tests/host_test.ml` serves its own modules from memory and reads `modules/core.sexp`.

## Native interfaces

```ocaml
type arity = Exactly of int | At_least of int
type native_definition = {
  name : string;
  arities : arity list;
  call : t -> Sexp_value.t list -> Sexp_value.t;
}
type interface = { namespace : string; natives : native_definition list }
```

An arity list has at most one `At_least`, and no two entries accept one count. The evaluator
checks the count of arguments before `call`, so the implementation only matches the declared
counts; `tests/host_test.ml` raises `Invalid_argument` for the others.

### Writing a native

```ocaml
let shout =
  { Sexp_eval.name = "shout"; arities = [ Sexp_eval.Exactly 1 ];
    call =
      (fun _ args ->
        match args with
        | [ Sexp_value.String s ] -> Sexp_value.String (String.uppercase_ascii s)
        | [ _ ] ->
          raise (Sexp_eval.Raised (Sexp_eval.error ~category:"type" "shout expects a string"))
        | _ -> invalid_arg "shout") }
```

- **Arguments** arrive evaluated. The native checks their kinds itself.
- **Errors**: raise `Sexp_eval.Raised` with a value of
  `Sexp_eval.error ~category ?data ?cause message`. The category is the keyword name without
  colon, with an optional namespace before `/`, such as `"build/missing"`. An error without
  location gets the location and trace of the call
  ([locations and traces](language.md#locations-and-traces)).
- **Exceptions**: `Sexp_value.Not_orderable` and `Division_by_zero` become ordinary errors;
  `Sexp_budget.Exhausted` and `Sexp_budget.Cancelled` must pass through. Any other exception is
  a [defect of the native](language.md#failures-of-natives) and reaches the host.
- **Budget**: `Sexp_eval.budget e` is the evaluation's budget. A loop whose length depends on the
  input calls `Sexp_budget.tick`; a large allocation is announced with `Sexp_budget.reserve`.
- **Callbacks**: `Sexp_eval.apply e f args` calls a function value
  ([calls](language.md#calls)).
- **Generated symbols**: `Sexp_eval.gensym e base`.

## Values

`Sexp_value.t` is the type of values. A symbol or collection carries an annotation (location,
metadata); a value made by a host takes `Sexp_value.no_annotation`. Collections are built with
`Sexp_value.Vector`, `Sexp_value.Map` and `Sexp_value.Set`, and numbers with `Sexp_number`; the
functions that loop take the budget.

```ocaml
let v = Sexp_value.Vector (Sexp_value.Vector.of_list budget items, Sexp_value.no_annotation)
let n = Sexp_value.Number (Sexp_number.of_int 42)
```

`Sexp_value.equal`, `Sexp_value.compare` and `Sexp_value.check_orderable` follow the
reference's [equality](language.md#equality) and [canonical order](language.md#canonical-order).
`Sexp_printer.to_string budget v` gives the
[canonical printing](language.md#canonical-printing-of-data).

To read a data file, use the data profile, which evaluates nothing:
`Sexp_reader.all budget Sexp_reader.Data ~source bytes`.

## Opaque host values

A host defines a type of [opaque values](language.md#host-values) and extends
`Sexp_value.Opaque.payload` with what they hold.

```ocaml
type Sexp_value.Opaque.payload += Pattern of string

let patterns =
  Sexp_value.Opaque.kind ~name:"my.host/pattern"
    ~print:(function Pattern p -> p | _ -> "")
    ~equal:(fun a b -> a = b)
    ~compare:None

let value = Sexp_value.Opaque.make patterns (Pattern "*.ml")
```

- `name` is what messages and printing show. `print` gives the TEXT of `#<NAME TEXT>`; an empty
  text prints `#<NAME>`.
- `equal` and `compare` receive two payloads of this type. With `compare`, the values are
  orderable; it is a total order that agrees with `equal`.
- Each call of `kind` defines a new type, even with an equal name.
- A native recognizes its values with `Sexp_value.Opaque.is` and reads them with
  `Sexp_value.Opaque.payload`.

## Capabilities

A [capability](language.md#capabilities) stands for a permission that the host can withdraw.

```ocaml
type Sexp_eval.Capability.resource += Journal of string list ref

let capability = Sexp_eval.Capability.create ~name:"journal" (Journal (ref []))
let handed = Sexp_eval.Capability.value capability

(* In a native: *)
match Sexp_eval.Capability.check e v with
| Journal lines -> (* use it *)
| _ -> (* a capability of another kind: raise a type error *)
```

- **Hand it to code** as an argument of a function that the host calls with `Sexp_eval.apply`.
  The core does not stop a host from also referring it into the root namespace or returning it
  from a native.
- **Check it** in every native that uses the resource: `Capability.check` raises a
  `:capability` error once it is revoked, and a `:type` error for a value that is not a
  capability. It accepts the capability of any resource, so the native checks the resource.
- **Revoke it** with `Capability.revoke`, at any time and when the resource ends.
  `Capability.revoked` tells whether it is.
- **What language code cannot do**: create or read one; keep one in a definition, directly or in
  a collection or an error; return one in a macro expansion; use it as a key or item; compare two
  as equal. A function may close over one, which the check of `def` does not see.

## Loading and running

| Function | Use |
|---|---|
| `Sexp_eval.load e name` | loads a module and those it requires ([loading](language.md#loading)) |
| `Sexp_eval.run e ~source bytes` | reads `bytes` with the code profile and evaluates each top-level form in the root namespace |
| `Sexp_eval.eval e form` | evaluates one form of `Sexp_reader.next`; raises |
| `Sexp_eval.eval_expanded e form` | as `eval`, and returns the [expansion](language.md#expansions) too |
| `Sexp_eval.apply e f args` | calls a function value; raises |
| `Sexp_eval.macroexpand_1 e form` | one macro expansion; raises |

Calling `load` while a load is in progress raises `Invalid_argument`. Loading a loaded module
does nothing. After a failure of `run`, `load` or `eval`, the evaluation is not to be continued.
A limit or a cancellation raised by `apply` ends the evaluation; the test host goes on after an
ordinary error from `apply`.

## Outcomes

`run` and `load` return an outcome
([outcome of an evaluation](language.md#outcome-of-an-evaluation))
and raise none of the exceptions that it stands for.

| Outcome | Carries |
|---|---|
| `Value v` | the value of the last form, `nil` for none; `nil` for a successful load |
| `Error e` | an uncaught error value: message, data, category, location, trace, cause |
| `Cancelled` | |
| `Limit kind` | `Time`, `Memory`, `Depth` or `Grace` |
| `Reader_refusal r` | location and message |
| `Analysis_refusal r` | location, message and expansion frames |
| `Load_refusal r` | message, and a location unless the refusal is of the host's own request |

`eval`, `eval_expanded`, `apply` and `macroexpand_1` raise instead: `Sexp_eval.Refused`,
`Sexp_eval.Raised`, `Sexp_budget.Exhausted` or `Sexp_budget.Cancelled`. A defect of a native
reaches the host as its own exception, from all of these functions.

`tests/lang_test.ml` shows how to report each outcome with its location and trace.

## Inspecting definitions

```ocaml
type definition = {
  name : string;
  metadata : Sexp_value.map option;
  value : Sexp_value.t option;   (* absent while the name is only declared *)
  defined_at : Sexp_value.location;
  macro : bool;
  private_ : bool;
}
```

- `Sexp_eval.namespaces e` gives the namespaces that language code defined: the root namespace,
  then the loaded modules in the order their evaluation started.
- `Sexp_eval.definitions e ~namespace` gives its definitions in definition order, private ones
  included, and raises `Invalid_argument` for another namespace, a native one included.
- `Sexp_eval.definition e ~namespace name` gives one.

Reading definitions is how a host finds what a module declares: nothing is registered by language
code. The test host runs every definition whose metadata has `:test true`: it calls, with `apply`,
a test without parameters, and reports one with
[parameters](library.md#parameters-of-a-test) as a failure without calling it.

## Descriptions

`Sexp_describe` gives descriptions as plain data of the language, which the canonical printer can
print and the data profile read. They are built from what is registered and defined. Names are
strings. The values of `:doc` and `:arglists` are given as they are: a description is plain data
when they are.

### A native interface

`Sexp_describe.interface i` needs no evaluation and gives:

```
{:namespace "NAME"
 :natives [{:name "NAME" :arities [ARITY …]} …]}
```

- The natives are sorted by name.
- `ARITY` is the integer `N` for `Exactly N`, and the vector `[N :more]` for `At_least N`, in the
  order in which the interface declares them.

### A namespace

`Sexp_describe.namespace e name` gives, for one of `Sexp_eval.namespaces`:

```
{:namespace "NAME"
 :definitions [{:name "NAME" :macro BOOLEAN :doc … :arglists …
                :source "SOURCE" :line L :column C} …]}
```

- There is one map for each public definition that has a value, in definition order. Private
  definitions and names only declared are absent.
- `:doc` and `:arglists` are the values of those keys in the metadata of the definition, and are
  absent when it has none.
- `:source`, `:line` and `:column` are the location of the definition.
- Another name raises `Invalid_argument`. The description is built under the evaluation's budget.

As maps, both print their keys in canonical order, not in the order above.

## Provenance

`Sexp_eval.sources e` gives every `found` that the resolver returned and the evaluation read, in
the order of first reading, those of a refused load included. A host uses it to know which bytes
a result depends on.
