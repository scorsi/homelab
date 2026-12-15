let compile_flags = ["-O0"; "-O2"; "-g0"; "-fPIC"; "-Wall"; "-Wextra"; "-Werror"]
let link_flags = ["-lunwind"; "-lutil"; "-lrt"; "-pthread"; "-lm"; "-ldl"]

let is_header (spec : Artifact.spec) = spec.kind = Artifact.c_header && spec.abi = Some "c"
let is_archive (spec : Artifact.spec) = spec.kind = Artifact.Static_archive && spec.abi = Some "c"
