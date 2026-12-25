/* The calls of Linux that the suite `supervision` needs in the processes that it starts: a filter
   that fails one read, private namespaces and mounts, the limit of descriptors, and a signal to a
   process group by the descriptor of its leader. */
#define _GNU_SOURCE
#include <errno.h>
#include <linux/filter.h>
#include <linux/seccomp.h>
#include <sched.h>
#include <signal.h>
#include <stddef.h>
#include <stdint.h>
#include <sys/mount.h>
#include <sys/prctl.h>
#include <sys/resource.h>
#include <sys/syscall.h>
#include <unistd.h>

#include <caml/memory.h>
#include <caml/mlvalues.h>
#include <caml/unixsupport.h>

#ifndef PIDFD_SIGNAL_PROCESS_GROUP
#define PIDFD_SIGNAL_PROCESS_GROUP (1U << 2)
#endif

/* The caller ends with its parent. */
value hlab_supervision_die_with(value parent)
{
  if (prctl(PR_SET_PDEATHSIG, SIGKILL) != 0)
    caml_uerror("prctl", Nothing);
  if (getppid() != Int_val(parent))
    _exit(1);
  return Val_unit;
}

/* From here on, for this process and what it starts, a read of one byte from the descriptor
   fails with EIO, and nothing else is changed. */
value hlab_supervision_fail_one_byte_reads(value descriptor)
{
  const uint32_t number = offsetof(struct seccomp_data, nr);
  const uint32_t fd = offsetof(struct seccomp_data, args);
  const uint32_t count = offsetof(struct seccomp_data, args) + 2 * sizeof(uint64_t);
  struct sock_filter instructions[] = {
    BPF_STMT(BPF_LD | BPF_W | BPF_ABS, number),
    BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, SYS_read, 0, 7),
    BPF_STMT(BPF_LD | BPF_W | BPF_ABS, fd),
    BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, (uint32_t)Int_val(descriptor), 0, 5),
    BPF_STMT(BPF_LD | BPF_W | BPF_ABS, count),
    BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, 1, 0, 3),
    BPF_STMT(BPF_LD | BPF_W | BPF_ABS, count + 4),
    BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, 0, 0, 1),
    BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ERRNO | EIO),
    BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ALLOW),
  };
  struct sock_fprog program = { sizeof instructions / sizeof instructions[0], instructions };
  if (prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0) != 0)
    caml_uerror("prctl PR_SET_NO_NEW_PRIVS", Nothing);
  if (prctl(PR_SET_SECCOMP, SECCOMP_MODE_FILTER, &program) != 0)
    caml_uerror("prctl PR_SET_SECCOMP", Nothing);
  return Val_unit;
}

value hlab_supervision_unshare_mounts(value unit)
{
  (void)unit;
  if (unshare(CLONE_NEWUSER | CLONE_NEWNS) != 0)
    caml_uerror("unshare", Nothing);
  if (mount(NULL, "/", NULL, MS_REC | MS_PRIVATE, NULL) != 0)
    caml_uerror("mount", Nothing);
  return Val_unit;
}

value hlab_supervision_bind(value source, value destination)
{
  if (mount(String_val(source), String_val(destination), NULL, MS_BIND, NULL) != 0)
    caml_uerror("mount", destination);
  return Val_unit;
}

value hlab_supervision_unmount(value point)
{
  if (umount2(String_val(point), UMOUNT_NOFOLLOW) != 0)
    caml_uerror("umount2", point);
  return Val_unit;
}

value hlab_supervision_limit_descriptors(value count)
{
  struct rlimit limit = { (rlim_t)Int_val(count), (rlim_t)Int_val(count) };
  if (setrlimit(RLIMIT_NOFILE, &limit) != 0)
    caml_uerror("setrlimit", Nothing);
  return Val_unit;
}

value hlab_supervision_pidfd_open(value pid)
{
  long fd = syscall(SYS_pidfd_open, Int_val(pid), 0);
  if (fd < 0)
    caml_uerror("pidfd_open", Nothing);
  return Val_int(fd);
}

/* SIGTERM to the group that the process of the descriptor leads. */
value hlab_supervision_terminate_group(value fd)
{
  if (syscall(SYS_pidfd_send_signal, Int_val(fd), SIGTERM, NULL, PIDFD_SIGNAL_PROCESS_GROUP) != 0)
    caml_uerror("pidfd_send_signal", Nothing);
  return Val_unit;
}
