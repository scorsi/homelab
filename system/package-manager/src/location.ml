let resolved path =
  match Unix.realpath path with
  | path -> Some path
  | exception Unix.Unix_error _ -> None

let inside parent path =
  String.equal parent path ||
  String.starts_with ~prefix:(if parent = "/" then parent else parent ^ "/") path
