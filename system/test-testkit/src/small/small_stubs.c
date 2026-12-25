/* The namespaces and mounts of the case that shows that a mount is not looked at. */
#define _GNU_SOURCE
#include <sched.h>
#include <sys/mount.h>

#include <caml/memory.h>
#include <caml/mlvalues.h>
#include <caml/unixsupport.h>

/* A new user namespace and a new mount namespace of the calling process. */
value hlab_small_unshare(value unit)
{
  (void)unit;
  if (unshare(CLONE_NEWUSER | CLONE_NEWNS) != 0)
    caml_uerror("unshare", Nothing);
  return Val_unit;
}

/* Nothing that is mounted from here on reaches the namespace that this one was made from. */
value hlab_small_mount_private(value unit)
{
  (void)unit;
  if (mount(NULL, "/", NULL, MS_REC | MS_PRIVATE, NULL) != 0)
    caml_uerror("mount", Nothing);
  return Val_unit;
}

value hlab_small_bind(value source, value target)
{
  CAMLparam2(source, target);
  if (mount(String_val(source), String_val(target), NULL, MS_BIND, NULL) != 0)
    caml_uerror("mount", target);
  CAMLreturn(Val_unit);
}
