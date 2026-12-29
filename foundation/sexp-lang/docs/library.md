# Standard library reference

The standard library is written in the language, over the special forms and the
[kernel](kernel.md). This reference describes its five namespaces:

| Namespace | Content | Used by a module |
|---|---|---|
| [`sexp-lang.core`](#sexp-langcore) | definitions, control, sequences, maps | implicitly |
| [`sexp-lang.string`](#sexp-langstring) | functions on strings | by requiring it |
| [`sexp-lang.set`](#sexp-langset) | functions on sets | by requiring it |
| [`sexp-lang.walk`](#sexp-langwalk) | rebuilding nested collections | by requiring it |
| [`sexp-lang.test`](#sexp-langtest) | tests in the language | by requiring it |

Where this reference differs from Clojure is listed in
[Differences from Clojure](differences-from-clojure.md#standard-library). The entries of the
tables follow the docstring and `:arglists` of each definition; the source files are the full
definitions.

## How library modules are found

The library is source text under `modules/`: no library code is embedded in a binary. A namespace
starts with the name of its product, which the path does not repeat: `PRODUCT.a.b` is the file
`modules/a/b.sexp` in a project of that product. So `sexp-lang.core` is `modules/core.sexp`, and
`sexp-lang.string` is `modules/string.sexp`.

The core of the language sees no file layout. A host's
[resolver](host-interface.md#resolver) maps a namespace name to bytes, and it is the host that
applies this mapping under a library root, such as `modules/`. A host that loads modules provides
the [kernel](kernel.md) and, for every module that does not state `{:sexp-lang/core false}`,
serves `sexp-lang.core`.

## `sexp-lang.core`

Every module [refers its public names implicitly](language.md#resolution-of-symbols), unless it
states `{:sexp-lang/core false}`; it cannot be required. A module cannot define a name of it. The
root namespace of a host does not refer it: there, its names are used in full, once it is loaded.

The module states `{:sexp-lang/core false}`: it is written over the special forms and the kernel
alone. Each definition comes after everything it uses, no name is declared ahead and none is
redefined; the `sexp-lang:core-order` test checks this.

An argument of the wrong kind that a function uses is a `:type` error, raised by a native that
the function calls or by the function itself ([errors](#errors-of-the-core)). `nil` is an empty
sequence.
Functions that return a sequence return a list unless stated.

In the tables, "(macro)" marks a macro.

### Bootstrap functions and predicates

| Name | Argument lists | Returns |
|---|---|---|
| `not` | `[x]` | true when x is false or nil, else false. |
| `nil?` | `[x]` | Whether x is nil. |
| `some?` | `[x]` | Whether x is not nil. |
| `second` | `[coll]` | The second item of coll, or nil. |
| `next` | `[coll]` | The items of coll after the first as a list, or nil when there is none. |
| `ffirst` | `[coll]` | The first item of the first item of coll. |
| `reverse` | `[coll]` | The list of the items of coll in reverse order. |
| `concat` | `[& colls]` | The list of the items of every coll, one coll after the other. |
| `boolean?` | `[x]` | Whether x is true or false. |
| `integer?` | `[x]` | Whether x is an integer. |
| `ratio?` | `[x]` | Whether x is an exact number that is not an integer. |
| `double?` | `[x]` | Whether x is a double. |
| `number?` | `[x]` | Whether x is a number. |
| `string?` | `[x]` | Whether x is a string. |
| `keyword?` | `[x]` | Whether x is a keyword. |
| `symbol?` | `[x]` | Whether x is a symbol. |
| `list?` | `[x]` | Whether x is a list. |
| `vector?` | `[x]` | Whether x is a vector. |
| `map?` | `[x]` | Whether x is a map. |
| `set?` | `[x]` | Whether x is a set. |
| `fn?` | `[x]` | Whether x is a function. |
| `error?` | `[x]` | Whether x is an error value. |
| `coll?` | `[x]` | Whether x is a list, a vector, a map or a set. |
| `sequential?` | `[x]` | Whether x is a list or a vector. |
| `last` | `[coll]` | The last item of coll, or nil. |
| `butlast` | `[coll]` | The list of the items of coll but the last, or nil when there is none. |
| `destructure-sequence` | `[x]` | The items that a sequential pattern takes from x: x itself, or () for nil. |
| `destructure-map` | `[x]` | The map or nil that a map pattern takes from x: x itself. |
| `destructure-arguments` | `[xs]` | The map of the keyword arguments xs, a list of alternating keys and values, or nil. |
| `destructure` | `[bindings]` `[bindings macro]` | The let* bindings of bindings, a vector of patterns and forms; macro names the errors. |

`destructure-sequence`, `destructure-map` and `destructure-arguments` are public because the
expansions of [destructuring patterns](#destructuring) call them. They are support for
expansions.

### Definition and binding macros

| Name | Argument lists | Returns |
|---|---|---|
| `fn` (macro) | `[name? [params*] & body]` `[name? & arities]` | A function with one or several arities, destructuring its parameters. |
| `let` (macro) | `[bindings & body]` | The value of body with the patterns of bindings bound, in order, to their values. |
| `loop` (macro) | `[bindings & body]` | As let, and a target for recur, which gives a new value to each pattern. |
| `defn` (macro) | `[name docstring? attributes? [params*] & body]` `[name docstring? attributes? & arities]` | Defines name as a function, with its docstring and attributes as metadata. |
| `defn-` (macro) | `[name docstring? attributes? [params*] & body]` `[name docstring? attributes? & arities]` | As defn, for a name that is private to its namespace. |
| `defmacro` (macro) | `[name docstring? attributes? [params*] & body]` `[name docstring? attributes? & arities]` | As defn, for a macro: its function receives forms and returns the form to evaluate. |
| `declare` (macro) | `[& names]` | Declares names that are defined later in the namespace. |

- `defn`, `defn-` and `defmacro` take a name, an optional docstring, an optional attribute map,
  then one arity or several. The docstring is the `:doc` metadata of the name, and the parameter
  vectors as written, in a list, are its `:arglists`. An attribute map overrides both.
- `defmacro` marks the name `:macro`; `defn-` marks it `:private`.
- There are no pre- or post-conditions, and `def` takes no docstring.
- Two plain parameters of one arity cannot have the same name: [`fn*`](language.md#fn) refuses
  it during analysis, so this is an analysis refusal and not a `:syntax` error.
- `loop` binds in the written order: each initial form sees the names of the patterns before it.

### Destructuring

The patterns of `fn`, `defn`, `defn-`, `defmacro`, `let`, `loop`, `for`, `if-let`, `when-let`,
`if-some` and `when-some` may destructure. The special forms `let*`, `fn*`, `loop*` and `catch`
bind plain symbols only.

| Pattern | Binds |
|---|---|
| `name` | the value |
| `_` | nothing: an ignored position, which may repeat and cannot be read afterwards |
| `[p1 p2 …]` | each pattern to the item at its position; a missing item is `nil` |
| `[… & p]` | `p` to the items that remain, as a list, or `nil` when none does |
| `[… :as name]` | `name` to the whole value; `:as` and its name come last |
| `{p key …}` | each pattern `p` to the value of `key` |
| `{:keys [a b] …}` | `a` to the value of `:a`, and so on |
| `{:strs [a b] …}` | `a` to the value of `"a"`, and so on |
| `{:syms [a b] …}` | `a` to the value of the symbol `a`, and so on |
| `{:ns/keys [a] …}` | `a` to the value of `:ns/a`; likewise `:ns/syms` |
| `{:or {name default} …}` | `default` to `name` when its key is absent |
| `{:as name …}` | `name` to the whole value |

- Patterns nest.
- A sequential pattern takes a list, a vector or `nil`; a map pattern takes a map or `nil`.
  Another value is a `:type` error.
- An item of `:keys` is a symbol, with or without namespace, or a keyword; an item of `:syms` is
  a symbol; an item of `:strs` is a symbol without namespace.
- `:or` needs a map from symbols to defaults.
- A map pattern after `&` takes keyword arguments: a list of alternating keys and values, in a
  binding form or in parameters. An odd number of items is a `:type` error.
- A malformed pattern is a `:syntax` error raised by the macro, whose message starts with the
  macro's name.

`destructure` takes a vector of patterns and forms and returns the bindings of a `let*`. When
every pattern is a plain symbol other than `_`, it returns the vector it was given. Its second
argument names the macro in errors, `"destructure"` by default.

### Control macros

| Name | Argument lists | Returns |
|---|---|---|
| `when` (macro) | `[test & body]` | The value of body when test is true, else nil. |
| `when-not` (macro) | `[test & body]` | The value of body when test is false, else nil. |
| `if-not` (macro) | `[test then]` `[test then else]` | The value of then when test is false, else that of else, or nil without it. |
| `cond` (macro) | `[& clauses]` | The value of the expression after the first true test, or nil when there is none. |
| `and` (macro) | `[& forms]` | The first value of forms that is false, evaluating no further, else the last; true for none. |
| `or` (macro) | `[& forms]` | The first value of forms that is true, evaluating no further, else the last; nil for none. |
| `if-let` (macro) | `[bindings then]` `[bindings then else]` | The value of then with the pattern bound when the bound value is true, else that of else. |
| `when-let` (macro) | `[bindings & body]` | The value of body with the pattern bound when the bound value is true, else nil. |
| `if-some` (macro) | `[bindings then]` `[bindings then else]` | The value of then with the pattern bound when the bound value is not nil, else that of else. |
| `when-some` (macro) | `[bindings & body]` | The value of body with the pattern bound when the bound value is not nil, else nil. |
| `case` (macro) | `[value & clauses]` `[value & clauses default]` | The value of the expression whose constant, or one of whose list of constants, equals value. |
| `condp` (macro) | `[pred value & clauses]` `[pred value & clauses default]` | The value of the expression of the first clause for which (pred test value) is true. |
| `comment` (macro) | `[& body]` | nil: the forms of body are read, but not evaluated. |

- `case` compares with `=`. A constant is not evaluated; a list groups several constants. A
  constant given twice is refused. Without a matching clause or a default, it raises a
  `:no-match` error. `condp` does the same.
- A clause of `condp` may be `test :>> f`: when `(pred test value)` is true, the result is `f`
  applied to it.

### Threading macros

| Name | Argument lists | Returns |
|---|---|---|
| `->` (macro) | `[value & forms]` | Threads value through forms, as the first argument of each call. |
| `->>` (macro) | `[value & forms]` | Threads value through forms, as the last argument of each call. |
| `as->` (macro) | `[value name & forms]` | Threads value through forms, each evaluated with name bound to the value of the one before. |
| `some->` (macro) | `[value & forms]` | As ->, but stops at the first nil and returns it. |
| `some->>` (macro) | `[value & forms]` | As ->>, but stops at the first nil and returns it. |
| `cond->` (macro) | `[value & clauses]` | Threads value, as -> does, through the form of each clause whose test is true. |
| `cond->>` (macro) | `[value & clauses]` | Threads value, as ->> does, through the form of each clause whose test is true. |

The last step of `as->`, `some->`, `some->>`, `cond->` and `cond->>` is in tail position.

### Predicates and numbers

| Name | Argument lists | Returns |
|---|---|---|
| `true?` | `[x]` | Whether x is the value true. |
| `false?` | `[x]` | Whether x is the value false. |
| `boolean` | `[x]` | false for nil and false, true for any other value. |
| `not=` | `[x]` `[x y]` `[x y & more]` | Whether some argument is not equal to the next. |
| `empty?` | `[coll]` | Whether coll has no item. |
| `not-empty` | `[coll]` | coll, or nil when it has no item. |
| `zero?` | `[x]` | Whether the number x is zero. |
| `pos?` | `[x]` | Whether the number x is greater than zero. |
| `neg?` | `[x]` | Whether the number x is less than zero. |
| `even?` | `[n]` | Whether the integer n is even. |
| `odd?` | `[n]` | Whether the integer n is odd. |
| `inc` | `[x]` | The number x plus one. |
| `dec` | `[x]` | The number x minus one. |
| `max` | `[x]` `[x y]` `[x y & more]` | The greatest of the numbers; the last one of equals, and NaN when there is one. |
| `min` | `[x]` `[x y]` `[x y & more]` | The least of the numbers; the last one of equals, and NaN when there is one. |
| `abs` | `[x]` | The absolute value of the number x. |

### Functions on functions

| Name | Argument lists | Returns |
|---|---|---|
| `identity` | `[x]` | x itself. |
| `constantly` | `[x]` | A function of any arguments that returns x. |
| `comp` | `[]` `[f]` `[f & fs]` | The function that applies fs from the last, which takes any arguments, to the first. |
| `partial` | `[f]` `[f & args]` | The function that calls f with args followed by its own arguments. |
| `complement` | `[f]` | The function that returns the negation of what f returns. |
| `juxt` | `[f & fs]` | The function that returns the vector of what each function returns for its arguments. |
| `fnil` | `[f x]` `[f x y]` `[f x y z]` | The function that calls f with a nil among its first arguments replaced by its default. |
| `every-pred` | `[pred & preds]` | The function that tells whether every predicate is true of every argument. It tries the predicates in order, each over all the arguments, up to the first false result. |
| `some-fn` | `[pred & preds]` | The function that returns the first true value of a predicate for an argument, else the last false one. It tries the predicates in order, each over all the arguments. |

`fnil` with N defaults returns a function of at least N arguments.

`max` and `min` take numbers only, a single argument included.

### Sequences

| Name | Argument lists | Returns |
|---|---|---|
| `some` | `[pred coll]` | The first true value of pred for an item of coll, or nil. |
| `every?` | `[pred coll]` | Whether pred is true of every item of coll. |
| `not-any?` | `[pred coll]` | Whether pred is true of no item of coll. |
| `not-every?` | `[pred coll]` | Whether pred is false of some item of coll. |
| `map` | `[f coll]` `[f coll & colls]` | The list of the values of f for the items of coll, or for those of each coll, side by side. |
| `mapv` | `[f coll]` `[f coll & colls]` | As map, but a vector. |
| `map-indexed` | `[f coll]` | The list of the values of f for the index of each item of coll and the item. |
| `filterv` | `[pred coll]` | As filter, but a vector. |
| `filter` | `[pred coll]` | The list of the items of coll of which pred is true. |
| `remove` | `[pred coll]` | The list of the items of coll of which pred is false. |
| `keep` | `[f coll]` | The list of the values of f for the items of coll that are not nil. |
| `keep-indexed` | `[f coll]` | The list of the values of f for the index of each item of coll and the item that are not nil. |
| `mapcat` | `[f coll & colls]` | The list of the items of every collection that f returns, called as map calls it. |
| `take` | `[n coll]` | The list of the first n items of coll, or of all when there are fewer. |
| `drop` | `[n coll]` | The list of the items of coll after the first n. |
| `take-while` | `[pred coll]` | The list of the items of coll before the first of which pred is false. |
| `drop-while` | `[pred coll]` | The list of the items of coll from the first of which pred is false. |
| `take-last` | `[n coll]` | The list of the last n items of coll, or of all when there are fewer. |
| `drop-last` | `[coll]` `[n coll]` | The list of the items of coll but the last n, one by default. |
| `take-nth` | `[n coll]` | The list of the first item of coll and of every nth one after it. |
| `nthrest` | `[coll n]` | The list of the items of coll after the first n. |
| `split-at` | `[n coll]` | The vector of the list of the first n items of coll and the list of the others. |
| `split-with` | `[pred coll]` | The vector of what take-while and drop-while return for pred and coll. |
| `range` | `[end]` `[start end]` `[start end step]` | The list of the numbers from start, 0 by default, to end excluded, by step, 1 by default. A step too small to change a double that it is added to is an :arithmetic error. |
| `repeat` | `[n x]` | The list of n times x. |
| `partition` | `[n coll]` `[n step coll]` | The list of the lists of n items of coll, step apart, n by default, without an incomplete one. |
| `partition-all` | `[n coll]` `[n step coll]` | As partition, with the incomplete lists at the end. |
| `partition-by` | `[f coll]` | The list of the lists of consecutive items of coll for which f returns equal values. |
| `group-by` | `[f coll]` | The map from each value of f, which must be orderable, to the vector of the items of coll that give it. |
| `frequencies` | `[coll]` | The map from each different item of coll to the number of times it is there. The items must be orderable. |
| `distinct` | `[coll]` | The list of the items of coll without those equal to an earlier one. The items must be orderable. |
| `dedupe` | `[coll]` | The list of the items of coll without those equal to the one just before. |
| `interleave` | `[& colls]` | The list of the first item of each coll, then the second ones, while every coll has one. |
| `interpose` | `[separator coll]` | The list of the items of coll with separator between them. |
| `flatten` | `[coll]` | The list of the items of coll, a list or a vector, and of those nested in it, at any depth. |
| `into` | `[to from]` | The collection to with the items of from added, as conj adds them. |
| `empty` | `[coll]` | The empty collection of the kind of coll, with its metadata; nil for nil. |
| `sort-by` | `[keyfn coll]` `[keyfn comparator coll]` | The list of the items of coll in the order of their keys, canonical or that of comparator. |
| `min-key` | `[keyfn x]` `[keyfn x & more]` | The argument with the least value of keyfn in the canonical order; the last one of equals. |
| `max-key` | `[keyfn x]` `[keyfn x & more]` | The argument with the greatest value of keyfn in the canonical order; the last one of equals. |
| `reductions` | `[f coll]` `[f init coll]` | The list of the successive accumulators of reduce for the same arguments. |
| `zipmap` | `[ks vs]` | The map from the items of ks to those of vs, side by side. |

- `map` and `mapv` with several collections stop at the end of the shortest. There is no
  transducer arity: `(map f)` is [refused during analysis](language.md#direct-calls).
- `take-nth`, `partition` and `partition-all` need positive integers. `range` refuses a step of
  zero, a `:type` error, and a step too small to change the double that it is added to, an
  `:arithmetic` error.
- The counts of `take`, `drop`, `take-last`, `drop-last`, `nthrest`, `split-at` and `repeat`
  are exact integers; another value is a `:type` error.
- `distinct`, `frequencies`, `group-by` and `zipmap` put items or values of the function in a
  set or as keys of a map, so those must be [orderable](language.md#canonical-order).
- `partition` takes no padding collection, and `into` takes exactly two arguments.
- `sort-by` without a comparator, `min-key` and `max-key` compare keys in the
  [canonical order](language.md#canonical-order).

### Maps

| Name | Argument lists | Returns |
|---|---|---|
| `key` | `[entry]` | The key of a map entry [k v]. |
| `val` | `[entry]` | The value of a map entry [k v]. |
| `find` | `[m k]` | The entry [k v] of the key k in m, a map or a vector, or nil. Its key is k as given, not the equal one that m has. |
| `get-in` | `[m ks]` `[m ks not-found]` | The value at the path ks in nested collections, or not-found, nil by default. |
| `update-in` | `[m ks f & args]` | m with the value at the path ks replaced by that of f for it and args. |
| `assoc-in` | `[m ks v]` | m with the value at the path ks set to v, and maps made for the missing levels. |
| `update` | `[m k f & args]` | m with the value of the key k replaced by that of f for it and args. |
| `merge` | `[& maps]` | The map of the entries of maps, the last one winning for a key; nil when all are nil. |
| `merge-with` | `[f & maps]` | As merge, with the value of f for the earlier and the later values of a key in several maps. |
| `select-keys` | `[m ks]` | The map of the entries of m, a map or a vector, whose key is in ks. Its keys are those of ks as given, not the equal ones that m has. |
| `reduce-kv` | `[f init coll]` | As reduce, f receiving the accumulator, then the key and the value of each entry of a map, or the index and the item of a vector. |
| `update-vals` | `[m f]` | The map of the keys of m with the value of f for each of its values. |
| `update-keys` | `[m f]` | The map of the values of m under the value of f for each of its keys. |

A map entry is a vector `[k v]`. `find` and `select-keys` give the key as it is passed to them,
not the equal one that the map has, and take a map, a vector or `nil`.

### Comprehension and metadata

| Name | Argument lists | Returns |
|---|---|---|
| `for` (macro) | `[bindings body]` | The list of the values of body for each item of the collections, the last one varying fastest. |
| `vary-meta` | `[x f & args]` | x with its metadata replaced by the value of f for it and args. |

`for` takes a vector of at least one pattern and collection, then one body form. Modifiers after a
pair are `:let [bindings]`, `:when test` and `:while test`. It is strict.

### Errors of the core

`TYPE` is the type of the value as `type` gives it, without its colon; `MACRO` is the name of the
macro that reads the form; `…` is the offending value or text, printed.

| Category | Message | Raised by |
|---|---|---|
| `:type` | `destructuring: expected a list, a vector or nil, got TYPE` | a sequential pattern |
| `:type` | `destructuring: expected a map or nil, got TYPE` | a map pattern |
| `:type` | `destructuring: expected a value for each keyword argument, got N items` | keyword arguments |
| `:type` | `destructuring: expected a list or nil, got TYPE` | `destructure-arguments` |
| `:type` | `flatten: expected a list, a vector or nil, got TYPE` | `flatten` |
| `:type` | `empty: expected a collection, got TYPE` | `empty` |
| `:type` | `key: expected a map entry, got TYPE` | `key` |
| `:type` | `val: expected a map entry, got TYPE` | `val` |
| `:type` | `find: expected a map, a vector or nil, got TYPE` | `find`, given another value |
| `:type` | `select-keys: expected a map, a vector or nil, got TYPE` | `select-keys` |
| `:type` | `merge: expected a map or nil, got TYPE` | `merge` |
| `:type` | `merge-with: expected a map or nil, got TYPE` | `merge-with` |
| `:type` | `reduce-kv: expected a map or nil, got TYPE` | `reduce-kv`, for what is not a vector |
| `:type` | `update-vals: expected a map or nil, got TYPE` | `update-vals` |
| `:type` | `update-keys: expected a map or nil, got TYPE` | `update-keys` |
| `:type` | `NAME: expected an integer, got TYPE` | `take`, `drop`, `take-last`, `drop-last`, `nthrest`, `split-at`, `repeat` |
| `:type` | `take-nth: expected a positive integer, got …` | `take-nth` |
| `:type` | `partition: expected a positive integer, got …` | `partition` |
| `:type` | `partition-all: expected a positive integer, got …` | `partition-all` |
| `:type` | `range: expected a step that is not zero, got …` | `range` |
| `:arithmetic` | `range: step STEP does not advance VALUE` | `range` |
| `:no-match` | `no clause matches …` | `case`, `condp` |

The macros raise the following `:syntax` errors while they expand, so that no `try` of the same
top-level form catches them. Their data is `{:form FORM}`.

| Message | Raised for |
|---|---|
| `MACRO: expected a symbol without namespace, a vector or a map to bind, got …` | a pattern of another kind |
| `MACRO: bindings must be a vector of an even number of forms` | a binding vector |
| `MACRO: :as must be followed by one symbol, the last` | a sequential pattern |
| `MACRO: & must be followed by a pattern` | a sequential pattern |
| `MACRO: & must be followed by one pattern, then only :as` | a sequential pattern |
| `MACRO: :as needs a symbol` | a map pattern |
| `MACRO: unknown option … in a map pattern` | a map pattern |
| `MACRO: :or needs a map from symbols to defaults` | a map pattern |
| `MACRO: … needs a vector of names` | `:keys`, `:strs`, `:syms` |
| `MACRO: … cannot be an item of …` | `:keys`, `:strs`, `:syms` |
| `MACRO: expected a vector of parameters` | a function |
| `MACRO: & must be followed by exactly one parameter, the last` | a function |
| `MACRO: expected [param...] body... or ([param...] body...)...` | a function |
| `MACRO: the name must be a symbol without namespace` | `fn`, `defn`, `defn-`, `defmacro` |
| `declare: a name must be a symbol without namespace` | `declare` |
| `cond: expected an expression after each test` | `cond` |
| `MACRO: expected a vector of one pattern and one form` | `if-let`, `when-let`, `if-some`, `when-some` |
| `case: duplicate constant …` | `case` |
| `condp: expected a function after :>>` | `condp` |
| `MACRO: () is not a call` | the threading macros |
| `as->: the name must be a symbol without namespace` | `as->` |
| `MACRO: expected a form after each test` | `cond->`, `cond->>` |
| `for: bindings must be a vector of an even number of forms, at least two` | `for` |
| `for: the first binding must be a pattern and a collection` | `for` |
| `for: unknown modifier …` | `for` |

## `sexp-lang.string`

Functions on strings, required as any module: `(:require [sexp-lang.string :as str])`. The
[string natives](kernel.md#strings-and-names) of the kernel, `str`, `subs` and `index-of` among
them, need no require.

| Name | Argument lists | Returns |
|---|---|---|
| `join` | `[coll]` `[separator coll]` | The string of the items of coll, as str writes them, with separator between them. |
| `split` | `[s separator]` `[s separator limit]` | The vector of the parts of s between the occurrences of the string separator. Without limit, or with 0, the empty strings at the end are left out; a positive limit is the greatest number of parts, the last one having the rest of s; with a negative one there is no limit. |
| `replace` | `[s match replacement]` | The string s with every occurrence of the string match replaced by replacement. |
| `replace-first` | `[s match replacement]` | The string s with the first occurrence of the string match replaced by replacement. |
| `split-lines` | `[s]` | The vector of the lines of s, ended by LF or CR LF, without the empty ones at the end. |
| `trim` | `[s]` | The string s without the whitespace at its start and at its end. |
| `triml` | `[s]` | The string s without the whitespace at its start. |
| `trimr` | `[s]` | The string s without the whitespace at its end. |
| `trim-newline` | `[s]` | The string s without the LF and CR at its end. |
| `blank?` | `[s]` | Whether s is nil, empty or made of whitespace. |
| `lower-case` | `[s]` | The string s with its ASCII letters in lower case. |
| `upper-case` | `[s]` | The string s with its ASCII letters in upper case. |
| `capitalize` | `[s]` | The string s with its first character in upper case and the others in lower case. |
| `reverse-string` | `[s]` | The string of the characters of s in reverse order. |
| `starts-with?` | `[s part]` | Whether the string s starts with the string part. |
| `ends-with?` | `[s part]` | Whether the string s ends with the string part. |
| `includes?` | `[s part]` | Whether the string part is in the string s. |
| `last-index-of` | `[s part]` `[s part from]` | The index of the last occurrence of the string part in s that starts at or before from, by default the end of s, or nil. |

- Separators and matches are strings; there are no regular expressions.
- An empty separator splits after each character.
- Whitespace is space, tab, LF, CR, form feed and vertical tab: the
  [reader's](language.md#source-text-and-locations) without the comma. `trim-newline` removes LF
  and CR only.
- Case functions change ASCII letters only.
- `blank?` accepts `nil`.
- `reverse-string` reverses Unicode scalar values.

An argument of the wrong kind is a `:type` error
`NAME: argument N: expected WHAT, got TYPE`, raised by the function under its own name.

## `sexp-lang.set`

Functions on sets, and two on maps. `nil` is an empty set and an empty map.

| Name | Argument lists | Returns |
|---|---|---|
| `union` | `[& sets]` | The set of the items of every set. |
| `intersection` | `[set & sets]` | The set of the items of the first set that are in every other. |
| `difference` | `[set & sets]` | The set of the items of the first set that are in no other. |
| `subset?` | `[a b]` | Whether every item of the set a is in the set b. |
| `superset?` | `[a b]` | Whether every item of the set b is in the set a. |
| `select` | `[pred xs]` | The set of the items of the set xs of which pred is true. |
| `rename-keys` | `[m renames]` | The map m with each key of the map renames that it has replaced by the value of that key there. |
| `map-invert` | `[m]` | The map from the values of m to their keys; of the keys of equal values, the last one. |

- An argument that is not a set or `nil` is a `:type` error
  `NAME: argument N: expected a set or nil, got TYPE`. `rename-keys` and `map-invert` report
  `a map or nil` in the same way.
- `union`, `intersection`, `difference` and `select` give sets.
- `rename-keys` of `nil` is `{}`.

## `sexp-lang.walk`

Functions that rebuild nested collections.

| Name | Argument lists | Returns |
|---|---|---|
| `walk` | `[inner outer form]` | What outer returns for form with each of its items, when it is a collection, replaced by the value of inner. An entry of a map for which inner returns nil is left out. |
| `postwalk` | `[f form]` | The form with each form in it, then itself, replaced by the value of f, the innermost first. |
| `prewalk` | `[f form]` | The form with itself, then each form in what results, replaced by the value of f. |
| `postwalk-replace` | `[replacements form]` | The form with each form that is a key of the map replacements replaced by its value, the innermost first. |
| `prewalk-replace` | `[replacements form]` | The form with each form that is a key of the map replacements replaced by its value, the outermost first: what replaces a form is visited too. |
| `keywordize-keys` | `[form]` | The form with the string keys of its maps, at any depth, replaced by keywords. |
| `stringify-keys` | `[form]` | The form with the keyword keys of its maps, at any depth, replaced by their names, as strings. |

- Lists, vectors, maps and sets are walked; any other value is passed to `outer` as it is. A
  collection keeps its metadata.
- A map is walked entry by entry, each a vector `[k v]`: the function returns an entry or a map,
  or `nil` to leave the entry out.
- `keywordize-keys` leaves keys that are not strings; a string that is not a valid keyword name
  is the `:type` error of [`keyword`](kernel.md#strings-and-names). `stringify-keys` leaves keys
  that are not keywords, and drops the namespace of those that are.
- `postwalk-replace` and `prewalk-replace` take a map or `nil`; another value is a `:type` error
  `NAME: argument 1: expected a map or nil, got TYPE`. A form that is not orderable is left as
  it is.
- The walking functions recurse: their depth follows the nesting of the form and counts against
  the [depth limit](language.md#limits).

## `sexp-lang.test`

### Writing a test

A test is a definition whose name carries `:test true` in its metadata and whose value is a
function. Its [parameters](#parameters-of-a-test) say what it needs from the host that runs it;
the language gives their names no meaning. It passes when the call returns and fails when it
raises: the error is the report. Loading a test namespace only defines names.

```
(ns sexp-lang.core-test
  (:require [sexp-lang.test :refer [deftest is testing]]))

(deftest second-test []
  (testing "vectors"
    (is (= 2 (second [1 2 3])))
    (is (thrown? :type (second "abc")) "a string is not a sequence")))
```

| Name | Argument lists | Returns |
|---|---|---|
| `failure` | `[form message detail data]` | The :test/failure error of the assertion form, for the expansions of is. |
| `described-failure` | `[description e]` | The :test/failure error e with description before its message, for the expansions of testing. |
| `is` (macro) | `[form]` `[form message]` | The value of form when it is true, else a :test/failure error. (is (= expected actual)) reports both values; (is (thrown? :category body...)) is the error of that category that body raises. |
| `testing` (macro) | `[description & body]` | The value of body; a :test/failure raised inside is raised again with description before its message. |
| `deftest` (macro) | `[name [params*] & body]` | Defines name as a test: a function of params, what the test needs from its host, that evaluates body. |

`failure` and `described-failure` are public for the expansions of `is` and `testing`. They are
support for expansions.

### Definition of a test

`(deftest name [parameter…] body…)` always has its parameter vector: `[]` is a pure test, which
needs nothing.

- The value is a function named `name`, with one arity of exactly those parameters, in that
  order. It returns the value of the last body form, or `nil` without any: an empty body passes.
- A parameter is a symbol without namespace. There is no `&` and no destructuring; `_` is an
  ordinary name. [`fn*`](language.md#fn) then applies its own refusals, such as that of a
  [reserved name](language.md#reserved-names-and-bindings), during analysis.
- The metadata of the definition is that written on the name, `:doc` for example, with `:test`
  and `:arglists` set by `deftest`, which replace those written there. `:test` is `true`.
  `:arglists` has the shape that `defn` gives it: the list of the one parameter vector as written,
  `([host log])` for `[host log]` and `([])` for `[]`.
- There is no docstring or attribute map after the name.

A malformed `deftest` is a `:syntax` error whose data is `{:form FORM}`. The checks are made in
the order of this table, the last three on each parameter in turn, from left to right; the first
that fails is reported.

| Refused | Message | `FORM` |
|---|---|---|
| a name that is not a symbol without namespace | `deftest: the name must be a symbol without namespace` | the name |
| a form after the name that is missing or is not a vector | `deftest: expected a vector of parameters after the name, [] for none` | that form, or `nil` when it is missing |
| a parameter that is not a symbol without namespace | `deftest: a parameter must be a symbol without namespace` | the parameter |
| the parameter `&` | `deftest: & cannot be a parameter` | `&` |
| a parameter equal to an earlier one | `deftest: duplicate parameter NAME` | the second occurrence |

The macro raises these errors while it expands, so they are located at its `throw`, in
`modules/test.sexp`; the `deftest` call is the site of the `Expansion` frame `deftest` of the
trace ([locations through expansions](language.md#locations-and-traces-through-expansions)).
`(deftest)`, without a name, is the `:arity` error of the macro.

### Parameters of a test

A host reads the parameters of a test from the metadata of its definition, without calling it:

- when `:arglists` is a list whose first item is a vector, they are the items of that vector;
- otherwise, `:arglists` being absent included, the test has none.

A host calls a test with one argument per parameter, in order. A host that cannot hand one of
them reports the test as a failure without calling it.

### Assertions

- `(is form)` and `(is form message)` return the value of `form` when it is true; `message` is
  evaluated only on failure.
- `(is (= expected actual))`, with `=` or `sexp-lang.kernel/=` and two arguments, evaluates both
  once and reports their values on failure.
- `(is (thrown? CATEGORY body…))` returns the error when the body raises one of that category, a
  keyword (`:default`: any). An error of another category propagates. `thrown?` is not a
  definition: it is a symbol that `is` recognizes, written without namespace, and is not referred.
  Without a category keyword it is a `:syntax` error,
  `is: expected (thrown? :category body...)`.

### Failures

A failed assertion is an error of category `:test/failure`, located at the `is` call. Its message
is, in order:

1. `assertion failed: FORM`, `FORM` printed;
2. ` — MESSAGE`, when a message is given;
3. ` (expected: E, actual: A)` for an equality, or ` (nothing was raised)` for `thrown?`, the
   values printed.

Its data is `{:form FORM}`, with `:expected` and `:actual` for an equality.

`(testing description body…)` returns the value of its body. A `:test/failure` raised inside is
raised again as a new failure, with `description: ` in front of the message, the same data, and
as cause the failure that the assertion raised, which keeps its location. Nested descriptions
accumulate, outermost first, and the cause remains the assertion's. Other errors pass unchanged.

### Kernel-only test namespaces

A namespace that states `{:sexp-lang/core false}` cannot require `sexp-lang.test`, which uses the
core. It writes its tests with special forms and raises with `throw`:

```
(def ^:test name (fn* [] …))
```

Such a definition records no `:arglists`, so that a host takes it as a test without parameters.

## Running the tests

### The test host

The program `tests/lang_test.ml` runs the tests written in the language. From the project
directory:

```
lang_test [TESTS_ROOT [LIBRARY_ROOT]]
```

The roots are `tests/modules` and `modules` by default. Every `*-test.sexp` file under the tests
root is a test namespace of the product `sexp-lang`, by the same mapping as the library:
`tests/modules/core-test.sexp` is `sexp-lang.core-test`. The other files of `tests/modules` are
scenario namespaces, which the test command runs. The resolver looks in the tests root,
then in the library root, and allows every require. It resolves only namespaces of the product;
another one is refused with `namespace N is not of the product sexp-lang`. Each namespace is
loaded in an evaluation of its own, with the kernel as the only interface, then each of its
definitions marked `:test` is run, in definition order. The limits of one namespace are 60 s of
processor time, 1 GiB and a depth of 10000.

This host hands nothing. It calls a test without [parameters](#parameters-of-a-test) with no
argument. A test with parameters is not called: it is a failure, and the later tests of the
namespace still run. A value that is not a function is reported first, whatever the parameters.

The host writes these lines on its standard output, in the order in which the namespaces and their
tests run. On standard error it writes only its usage line, for wrong arguments, and then nothing on
standard output; what the OCaml runtime may write there on a crash is not specified.

| Output line | Meaning |
|---|---|
| `PASS NAMESPACE (N tests)` | every test of the namespace passed |
| `FAIL NAMESPACE/TEST: MESSAGE at SOURCE:L:C` | a test failed; the trace follows as `in NAME (…)` and `expanding NAME (…)` lines, then each cause as `caused by: …` |
| `FAIL NAMESPACE/TEST: KIND limit` | a limit ended the test: KIND is `time`, `memory`, `depth` or `grace`; no other line follows |
| `FAIL NAMESPACE/TEST: cancelled` | the test ended as cancelled; no other line follows |
| `FAIL NAMESPACE/TEST: the test has parameters, which this host does not hand: [NAME …] at SOURCE:L:C` | the test has parameters: the vector printed, then the location of the definition (`defined_at`), the name in the `deftest`; no other line follows |
| `FAIL NAMESPACE: …` | the namespace did not load, or has no test |
| `N namespaces, M tests, K failures` | the last line |

In every `FAIL` and `caused by:` line, ` at SOURCE:L:C` is present exactly when what the line reports
has a location:

- an error has the one that it carries, and may carry none
  ([locations and traces](language.md#locations-and-traces)). So the `:arity` error of the call that
  the host itself makes has none: a test `(def ^:test t (fn* [x] x))`, which records no `:arglists`,
  gives `FAIL NAMESPACE/t: wrong number of arguments (0) passed to fn`;
- a test that is not a function has the location of its definition;
- a reader or analysis refusal always has one, and a load refusal unless it is of the request of the
  host itself;
- a limit, a cancellation and a defect of a native have none.

A limit or a cancellation while a namespace loads gives the same text after `FAIL NAMESPACE: `.

The exit status is 0 without failure, 1 otherwise, and 2 for wrong arguments. A missing test
file, a namespace without any test, a test that is not a function, a test with parameters and a
path that cannot name a namespace are failures. A limit, a cancellation or a defect of a native
ends the tests of its namespace.

The build has one test target per library namespace: `sexp-lang:lang-kernel`, `lang-core`,
`lang-string`, `lang-set`, `lang-walk` and `lang-test`. Each has as run sources its test file and
the library modules that it loads, so that editing a module reruns only the runs that read it.

### The order of the core

`tests/core_order_test.ml`, the target `sexp-lang:core-order`, checks that `core.sexp`:

- declares no name in its source, neither by `def` without a value nor by `declare`;
- declares none in its expansions: its forms are also evaluated one by one, the expansion of each
  is examined, and no definition is without a value after a form;
- states `{:sexp-lang/core false}`;
- loads over the kernel alone.

The language itself refuses the use of a name before its definition, unless the name was
declared, and a second definition. The program also checks each of its rules against small
sources that the rule must refuse.
