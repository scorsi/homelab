# Differences from Clojure

The language is inspired by Clojure and differs where that serves its goals
(SEXP-LANG-ADR-0001). This page lists the deliberate differences; each line links to the section
that specifies it.

## Reader and notations

- There are no character literals. ([Refusals](language.md#reader-refusals))
- There are no regular expression literals. ([Refusals](language.md#reader-refusals))
- There are no tagged literals, reader conditionals, `#=`, `#'`, `#!` or namespaced map
  literals. ([Refusals](language.md#reader-refusals))
- `::name` keywords and `@x` are refused. ([Refusals](language.md#reader-refusals))
- Symbols and keywords are ASCII only, with a fixed set of characters.
  ([Symbols and keywords](language.md#symbols-and-keywords))
- `#` ends a name only, for syntax-quote. ([Symbols and keywords](language.md#symbols-and-keywords))
- Host interop notations are refused. ([Symbols and keywords](language.md#symbols-and-keywords))
- A string has only the escapes `\"` `\\` `\n` `\t` `\r` and `\uXXXX`.
  ([Strings](language.md#strings))
- Hexadecimal, radix and octal numbers, the suffixes `N` and `M`, leading zeros, `1.` and `.5`
  are refused. ([Numbers](language.md#numbers))
- Type hints are refused. ([Metadata](language.md#metadata))
- A function shorthand has at most `%20`. ([Function shorthand](language.md#function-shorthand))
- A data file is read by a profile that accepts literal values only and evaluates nothing.
  ([Profiles](language.md#profiles))

## Values, numbers and equality

- `0.0` and `-0.0` are not `=`. ([Equality](language.md#equality))
- Exact integers have any size: there is no overflow. ([Numbers](language.md#numbers))
- Only orderable values are map keys and set items: no function, error, capability or `NaN`.
  ([Canonical order](language.md#canonical-order))
- Maps and sets iterate and print in one canonical order.
  ([Canonical order](language.md#canonical-order))
- Errors are values of the language with a category keyword, not host exceptions.
  ([Errors](language.md#errors))

## Evaluation, definitions and macros

- Evaluation is strict: there are no lazy or infinite sequences.
  ([Analysis and evaluation](language.md#analysis-and-evaluation))
- There are no mutable references, dynamic variables, `eval` or `load`, and evaluation has no
  input, output, clock, randomness, thread or process.
  ([Deliberate differences](language.md#deliberate-differences))
- There are no protocols, multimethods or records.
  ([Deliberate differences](language.md#deliberate-differences))
- Only functions are callable: not keywords, maps, sets or vectors. ([Calls](language.md#calls))
- Every call in tail position of a function consumes no depth. ([Calls](language.md#calls))
- A direct call of a definition or a native whose arities are known, or of the enclosing function by
  its self name, with a count of arguments that no arity accepts, is refused during analysis: nothing
  of its top-level form is evaluated.
  ([Direct calls](language.md#direct-calls))
- `def` is allowed at top level only, a name is defined once, and `def` takes no docstring.
  ([`def`](language.md#def))
- Two plain parameters of one arity cannot have the same name: the special form refuses them
  during analysis, not with a `:syntax` error.
  ([Definition macros](library.md#definition-and-binding-macros))
- Special form names cannot be bound or shadowed.
  ([Reserved names](language.md#reserved-names-and-bindings))
- `throw` accepts an error value only. ([`throw`](language.md#throw))
- `catch` names a category keyword or `:default`, not a class.
  ([`try`](language.md#try-catch-and-finally))
- A macro receives only its argument forms: there is no `&form` or `&env`.
  ([Macros](language.md#macros))
- Syntax-quote refuses a symbol that does not resolve, and a nested syntax-quote.
  ([Syntax-quote](language.md#syntax-quote))
- `x#` is a new symbol at each evaluation of a syntax-quote, not once per reading.
  ([Generated symbols](language.md#generated-symbols))

## Modules

- An `ns` form has only `:require` clauses, whose specs are vectors with `:as` and `:refer`;
  `:refer :all` is refused. ([Modules](language.md#modules-and-the-ns-form))
- A private definition is refused outside its namespace, even by its full name, including in
  the expansion of a macro. ([Privacy](language.md#privacy-and-referred-names))
- A module cannot define a name that it refers, implicitly or explicitly.
  ([Privacy and referred names](language.md#privacy-and-referred-names))
- Modules are loaded from their `ns` forms before evaluation: there is no `require` at run time.
  ([Loading](language.md#loading))

## Kernel functions

- Strings are not sequences: there is no character type.
  ([Sequence view](kernel.md#sequence-view))
- Natives are strict about the kinds they accept and raise `:type` errors instead of returning
  `nil`. ([Argument errors](kernel.md#argument-errors))
- `ex-message` and the like refuse a value that is not an error.
  ([Errors and metadata](kernel.md#errors-and-metadata))
- Functions carry no metadata. ([Errors and metadata](kernel.md#errors-and-metadata))
- `sort`, `keys`, `vals` and `seq` return lists. ([Collections](kernel.md#collections))
- `error` exists, to give an error a category.
  ([Errors and metadata](kernel.md#errors-and-metadata))
- There are no transients, `reduced`, bit operations or unchecked arithmetic.
  ([Kernel differences](kernel.md#deliberate-differences-from-clojure))

## Standard library

- Every sequence function returns at once, a list unless stated; there is no transducer arity.
  ([Sequences](library.md#sequences))
- `(range)`, `(repeat x)`, `iterate`, `cycle`, `repeatedly` and `lazy-seq` do not exist.
  ([Sequences](library.md#sequences))
- `partition` has no padding argument, and `into` takes exactly two arguments.
  ([Sequences](library.md#sequences))
- `range` refuses a step of zero. ([Sequences](library.md#sequences))
- `flatten` takes a list, a vector or `nil`, and flattens lists and vectors only.
  ([Sequences](library.md#sequences))
- `distinct`, `frequencies` and `group-by` need orderable items or keys.
  ([Sequences](library.md#sequences))
- `find` and `select-keys` give the key as it is passed, not the one that the map has.
  ([Maps](library.md#maps))
- The depth of the walking functions follows the nesting of the form and counts against the
  depth limit. ([`sexp-lang.walk`](library.md#sexp-langwalk))
- `for` is strict and takes one body form.
  ([Comprehension](library.md#comprehension-and-metadata))
- `_` in a destructuring pattern cannot be read afterwards.
  ([Destructuring](library.md#destructuring))
- A sequential pattern takes only a list, a vector or `nil`, and a map pattern a map or `nil`.
  ([Destructuring](library.md#destructuring))
- Keyword arguments are alternating keys and values: a trailing map is not accepted.
  ([Destructuring](library.md#destructuring))
- `fn`, `defn` and `defmacro` take no pre- or post-conditions.
  ([Definition macros](library.md#definition-and-binding-macros))
- `case` and `condp` without a matching clause raise a `:no-match` error.
  ([Control macros](library.md#control-macros))
- `doseq`, `dotimes`, `while`, `doto`, `println`, atoms, `letfn` and `assert` do not exist: most
  of them serve effects, which evaluation does not have.
  ([Deliberate differences](language.md#deliberate-differences))
- The string library is `sexp-lang.string`; its separators and matches are strings, not regular
  expressions. ([`sexp-lang.string`](library.md#sexp-langstring))
- The reverse of a string is `reverse-string`, not `reverse`, because a module cannot define a
  name of the core that it refers. ([`sexp-lang.string`](library.md#sexp-langstring))
- There is no `sexp-lang.string/index-of`: the kernel's `index-of` is referred everywhere.
  ([`sexp-lang.string`](library.md#sexp-langstring))
- `trim`, `triml`, `trimr` and `blank?` treat six ASCII characters as whitespace, not Unicode
  spaces; the comma, which the reader skips, is not one of them.
  ([`sexp-lang.string`](library.md#sexp-langstring))
- Case functions change ASCII letters only. ([`sexp-lang.string`](library.md#sexp-langstring))
- Set functions refuse an argument that is not a set or `nil`, and there are no relational
  functions (`join`, `project`, `index`, `rename`). ([`sexp-lang.set`](library.md#sexp-langset))
- `keywordize-keys` refuses a string that is not a valid keyword name.
  ([`sexp-lang.walk`](library.md#sexp-langwalk))
- Tests are definitions marked `:test`, run by a host; `thrown?` takes a category keyword.
  ([`sexp-lang.test`](library.md#sexp-langtest))
- `deftest` takes a vector of parameters after the name, always written: what the test needs from
  its host. ([Definition of a test](library.md#definition-of-a-test))
