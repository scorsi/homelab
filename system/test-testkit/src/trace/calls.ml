(* The table of the system calls of x86-64 Linux 6.18, by the names of the kernel's own table,
   and of the kinds of their arguments (docs/tracer.md, "Output").

   A row is a number, then the name and a letter for each argument, in order:

   d  a descriptor                       i  a signed number of 32 bits
   s  a path or a string                 u  an unsigned number of 32 bits
   b  a buffer that is written, whose    l  a signed number of 64 bits
      length is the next argument        z  an unsigned number of 64 bits
   -  an argument that is not decoded: an address, or a number whose meaning another argument
      decides

   and " >d" when the call returns a descriptor. *)
let rows = [
    0, "read d-z"; 1, "write dbz"; 2, "open suu >d"; 3, "close d"; 4, "stat s-"; 5, "fstat d-";
    6, "lstat s-"; 7, "poll -ui"; 8, "lseek dlu"; 9, "mmap -zuudz"; 10, "mprotect -zu";
    11, "munmap -z"; 12, "brk -"; 13, "rt_sigaction i--z"; 14, "rt_sigprocmask i--z";
    15, "rt_sigreturn"; 16, "ioctl du-"; 17, "pread64 d-zl"; 18, "pwrite64 dbzl"; 19, "readv d-z";
    20, "writev d-z"; 21, "access su"; 22, "pipe -"; 23, "select i----"; 24, "sched_yield";
    25, "mremap -zzu-"; 26, "msync -zu"; 27, "mincore -z-"; 28, "madvise -zi"; 29, "shmget izu";
    30, "shmat i-u"; 31, "shmctl ii-"; 32, "dup d >d"; 33, "dup2 dd >d"; 34, "pause";
    35, "nanosleep --"; 36, "getitimer i-"; 37, "alarm u"; 38, "setitimer i--"; 39, "getpid";
    40, "sendfile dd-z"; 41, "socket iii >d"; 42, "connect d-u"; 43, "accept d-- >d";
    44, "sendto dbzu-u"; 45, "recvfrom d-zu--"; 46, "sendmsg d-u"; 47, "recvmsg d-u";
    48, "shutdown di"; 49, "bind d-u"; 50, "listen di"; 51, "getsockname d--";
    52, "getpeername d--"; 53, "socketpair iii-"; 54, "setsockopt dii-u"; 55, "getsockopt dii--";
    56, "clone z----"; 57, "fork"; 58, "vfork"; 59, "execve s--"; 60, "exit i"; 61, "wait4 i-u-";
    62, "kill ii"; 63, "uname -"; 64, "semget iiu"; 65, "semop i-z"; 66, "semctl iii-";
    67, "shmdt -"; 68, "msgget iu"; 69, "msgsnd i-zu"; 70, "msgrcv i-zlu"; 71, "msgctl ii-";
    72, "fcntl di-"; 73, "flock du"; 74, "fsync d"; 75, "fdatasync d"; 76, "truncate sl";
    77, "ftruncate dl"; 78, "getdents d-u"; 79, "getcwd -z"; 80, "chdir s"; 81, "fchdir d";
    82, "rename ss"; 83, "mkdir su"; 84, "rmdir s"; 85, "creat su >d"; 86, "link ss";
    87, "unlink s"; 88, "symlink ss"; 89, "readlink s-z"; 90, "chmod su"; 91, "fchmod du";
    92, "chown suu"; 93, "fchown duu"; 94, "lchown suu"; 95, "umask u"; 96, "gettimeofday --";
    97, "getrlimit u-"; 98, "getrusage i-"; 99, "sysinfo -"; 100, "times -"; 101, "ptrace li--";
    102, "getuid"; 103, "syslog i-i"; 104, "getgid"; 105, "setuid u"; 106, "setgid u";
    107, "geteuid"; 108, "getegid"; 109, "setpgid ii"; 110, "getppid"; 111, "getpgrp";
    112, "setsid"; 113, "setreuid uu"; 114, "setregid uu"; 115, "getgroups i-";
    116, "setgroups i-"; 117, "setresuid uuu"; 118, "getresuid ---"; 119, "setresgid uuu";
    120, "getresgid ---"; 121, "getpgid i"; 122, "setfsuid u"; 123, "setfsgid u"; 124, "getsid i";
    125, "capget --"; 126, "capset --"; 127, "rt_sigpending -z"; 128, "rt_sigtimedwait ---z";
    129, "rt_sigqueueinfo ii-"; 130, "rt_sigsuspend -z"; 131, "sigaltstack --"; 132, "utime s-";
    133, "mknod suu"; 134, "uselib s"; 135, "personality u"; 136, "ustat u-"; 137, "statfs s-";
    138, "fstatfs d-"; 139, "sysfs i--"; 140, "getpriority ii"; 141, "setpriority iii";
    142, "sched_setparam i-"; 143, "sched_getparam i-"; 144, "sched_setscheduler ii-";
    145, "sched_getscheduler i"; 146, "sched_get_priority_max i"; 147, "sched_get_priority_min i";
    148, "sched_rr_get_interval i-"; 149, "mlock -z"; 150, "munlock -z"; 151, "mlockall u";
    152, "munlockall"; 153, "vhangup"; 154, "modify_ldt i-z"; 155, "pivot_root ss";
    156, "_sysctl -"; 157, "prctl i----"; 158, "arch_prctl i-"; 159, "adjtimex -";
    160, "setrlimit u-"; 161, "chroot s"; 162, "sync"; 163, "acct s"; 164, "settimeofday --";
    165, "mount sssz-"; 166, "umount2 su"; 167, "swapon su"; 168, "swapoff s"; 169, "reboot iiu-";
    170, "sethostname sz"; 171, "setdomainname sz"; 172, "iopl u"; 173, "ioperm zzi";
    174, "create_module sz"; 175, "init_module -zs"; 176, "delete_module su";
    177, "get_kernel_syms -"; 178, "query_module si-z-"; 179, "quotactl usu-";
    180, "nfsservctl i--"; 181, "getpmsg -----"; 182, "putpmsg -----"; 183, "afs_syscall -----";
    184, "tuxcall ---"; 185, "security ---"; 186, "gettid"; 187, "readahead dlz";
    188, "setxattr ss-zu"; 189, "lsetxattr ss-zu"; 190, "fsetxattr ds-zu"; 191, "getxattr ss-z";
    192, "lgetxattr ss-z"; 193, "fgetxattr ds-z"; 194, "listxattr s-z"; 195, "llistxattr s-z";
    196, "flistxattr d-z"; 197, "removexattr ss"; 198, "lremovexattr ss"; 199, "fremovexattr ds";
    200, "tkill ii"; 201, "time -"; 202, "futex -iu---"; 203, "sched_setaffinity iu-";
    204, "sched_getaffinity iu-"; 205, "set_thread_area -"; 206, "io_setup u-";
    207, "io_destroy -"; 208, "io_getevents -ll--"; 209, "io_submit -l-"; 210, "io_cancel ---";
    211, "get_thread_area -"; 212, "lookup_dcookie z-z"; 213, "epoll_create i >d";
    214, "epoll_ctl_old ----"; 215, "epoll_wait_old ----"; 216, "remap_file_pages -zuzu";
    217, "getdents64 d-u"; 218, "set_tid_address -"; 219, "restart_syscall";
    220, "semtimedop i-z-"; 221, "fadvise64 dlli"; 222, "timer_create i--";
    223, "timer_settime iu--"; 224, "timer_gettime i-"; 225, "timer_getoverrun i";
    226, "timer_delete i"; 227, "clock_settime i-"; 228, "clock_gettime i-";
    229, "clock_getres i-"; 230, "clock_nanosleep iu--"; 231, "exit_group i";
    232, "epoll_wait d-ii"; 233, "epoll_ctl did-"; 234, "tgkill iii"; 235, "utimes s-";
    236, "vserver -----"; 237, "mbind -zi-zu"; 238, "set_mempolicy i-z";
    239, "get_mempolicy --z-u"; 240, "mq_open suu- >d"; 241, "mq_unlink s";
    242, "mq_timedsend dbzu-"; 243, "mq_timedreceive d-z--"; 244, "mq_notify d-";
    245, "mq_getsetattr d--"; 246, "kexec_load -z-u"; 247, "waitid ii-u-"; 248, "add_key ss-zi";
    249, "request_key sssi"; 250, "keyctl i----"; 251, "ioprio_set iii"; 252, "ioprio_get ii";
    253, "inotify_init >d"; 254, "inotify_add_watch dsu"; 255, "inotify_rm_watch di";
    256, "migrate_pages iz--"; 257, "openat dsuu >d"; 258, "mkdirat dsu"; 259, "mknodat dsuu";
    260, "fchownat dsuuu"; 261, "futimesat ds-"; 262, "newfstatat ds-u"; 263, "unlinkat dsu";
    264, "renameat dsds"; 265, "linkat dsdsu"; 266, "symlinkat sds"; 267, "readlinkat ds-z";
    268, "fchmodat dsu"; 269, "faccessat dsu"; 270, "pselect6 i-----"; 271, "ppoll -u--z";
    272, "unshare u"; 273, "set_robust_list -z"; 274, "get_robust_list i--"; 275, "splice d-d-zu";
    276, "tee ddzu"; 277, "sync_file_range dllu"; 278, "vmsplice d-zu"; 279, "move_pages iz---u";
    280, "utimensat ds-u"; 281, "epoll_pwait d-ii-z"; 282, "signalfd d-z >d";
    283, "timerfd_create iu >d"; 284, "eventfd u >d"; 285, "fallocate dull";
    286, "timerfd_settime du--"; 287, "timerfd_gettime d-"; 288, "accept4 d--u >d";
    289, "signalfd4 d-zu >d"; 290, "eventfd2 uu >d"; 291, "epoll_create1 u >d";
    292, "dup3 ddu >d"; 293, "pipe2 -u"; 294, "inotify_init1 u >d"; 295, "preadv d-zl";
    296, "pwritev d-zl"; 297, "rt_tgsigqueueinfo iii-"; 298, "perf_event_open -iidu >d";
    299, "recvmmsg d-uu-"; 300, "fanotify_init uu >d"; 301, "fanotify_mark duzds";
    302, "prlimit64 iu--"; 303, "name_to_handle_at ds--u"; 304, "open_by_handle_at d-u >d";
    305, "clock_adjtime i-"; 306, "syncfs d"; 307, "sendmmsg d-uu"; 308, "setns du";
    309, "getcpu ---"; 310, "process_vm_readv i-z-zu"; 311, "process_vm_writev i-z-zu";
    312, "kcmp iiizz"; 313, "finit_module dsu"; 314, "sched_setattr i-u";
    315, "sched_getattr i-uu"; 316, "renameat2 dsdsu"; 317, "seccomp uu-"; 318, "getrandom -zu";
    319, "memfd_create su >d"; 320, "kexec_file_load ddz-u"; 321, "bpf i-u";
    322, "execveat ds--u"; 323, "userfaultfd u >d"; 324, "membarrier iui"; 325, "mlock2 -zu";
    326, "copy_file_range d-d-zu"; 327, "preadv2 d-zllu"; 328, "pwritev2 d-zllu";
    329, "pkey_mprotect -zui"; 330, "pkey_alloc uu"; 331, "pkey_free i"; 332, "statx dsuu-";
    333, "io_pgetevents -ll---"; 334, "rseq -uuu"; 335, "uretprobe"; 336, "uprobe";
    424, "pidfd_send_signal di-u"; 425, "io_uring_setup u- >d"; 426, "io_uring_enter duuu-z";
    427, "io_uring_register du-u"; 428, "open_tree dsu >d"; 429, "move_mount dsdsu";
    430, "fsopen su >d"; 431, "fsconfig dus-i"; 432, "fsmount duu >d"; 433, "fspick dsu >d";
    434, "pidfd_open iu >d"; 435, "clone3 -z"; 436, "close_range uuu"; 437, "openat2 ds-z >d";
    438, "pidfd_getfd diu >d"; 439, "faccessat2 dsuu"; 440, "process_madvise d-ziu";
    441, "epoll_pwait2 d-i--z"; 442, "mount_setattr dsu-z"; 443, "quotactl_fd duu-";
    444, "landlock_create_ruleset -zu"; 445, "landlock_add_rule du-u";
    446, "landlock_restrict_self du"; 447, "memfd_secret u >d"; 448, "process_mrelease du";
    449, "futex_waitv -uu-i"; 450, "set_mempolicy_home_node -zzu"; 451, "cachestat d--u";
    452, "fchmodat2 dsuu"; 453, "map_shadow_stack -zu"; 454, "futex_wake -zlu";
    455, "futex_wait -zzu-i"; 456, "futex_requeue -uii"; 457, "statmount --zu";
    458, "listmount --zu"; 459, "lsm_get_self_attr u--u"; 460, "lsm_set_self_attr u-uu";
    461, "lsm_list_modules --u"; 462, "mseal -zz"; 463, "setxattrat dsus-z";
    464, "getxattrat dsus-z"; 465, "listxattrat dsu-z"; 466, "removexattrat dsus";
    467, "open_tree_attr dsu-z >d"; 468, "file_getattr ds-zu"; 469, "file_setattr ds-zu";
  ]

type kind =
  | Descriptor
  | Text
  | Buffer
  | Signed_32
  | Unsigned_32
  | Signed_64
  | Unsigned_64
  | Undecoded

type call = { name : string; arguments : kind list; opens : bool }

let kind = function
  | 'd' -> Descriptor
  | 's' -> Text
  | 'b' -> Buffer
  | 'i' -> Signed_32
  | 'u' -> Unsigned_32
  | 'l' -> Signed_64
  | 'z' -> Unsigned_64
  | '-' -> Undecoded
  | letter -> invalid_arg (Printf.sprintf "Calls: unknown kind %C" letter)

let call row =
  let make name letters opens =
    { name; arguments = List.map kind (List.of_seq (String.to_seq letters)); opens }
  in
  match String.split_on_char ' ' row with
  | [ name ] -> make name "" false
  | [ name; ">d" ] -> make name "" true
  | [ name; letters ] -> make name letters false
  | [ name; letters; ">d" ] -> make name letters true
  | _ -> invalid_arg ("Calls: " ^ row)

let by_number = Hashtbl.of_seq (Seq.map (fun (n, row) -> n, call row) (List.to_seq rows))
let by_name = Hashtbl.of_seq (Seq.map (fun (n, call) -> call.name, n) (Hashtbl.to_seq by_number))

(* A number that the table lacks is named by itself, and none of its arguments is known. *)
let find number =
  match Hashtbl.find_opt by_number number with
  | Some call -> call
  | None -> { name = Printf.sprintf "call-%d" number; arguments = []; opens = false }

(* The number of a name, as [find] gives it. *)
let number name =
  match Hashtbl.find_opt by_name name with
  | Some _ as found -> found
  | None ->
    let numbered =
      if String.starts_with ~prefix:"call-" name then
        int_of_string_opt (String.sub name 5 (String.length name - 5))
      else None
    in
    match numbered with
    | Some n when n >= 0 && (find n).name = name -> numbered
    | _ -> None

let execve = 59
let execveat = 322
let exit_group = 231
let restart_syscall = 219
let close = 3
let creates number = List.mem number [ 56; 57; 58; 435 ]  (* clone, fork, vfork, clone3 *)

(* Whether this call returns a descriptor: [fcntl] does for F_DUPFD and F_DUPFD_CLOEXEC. *)
let opens number arguments =
  if number = 72 then List.mem (Int64.to_int32 arguments.(1)) [ 0l; 1030l ]
  else (find number).opens

(* The errors of errno.h for x86-64 Linux; the first name of a number is the one written. The
   codes after them are the kernel's own: a tracer sees them where a signal stopped a call. *)
let errors = [
    1, "EPERM"; 2, "ENOENT"; 3, "ESRCH"; 4, "EINTR"; 5, "EIO"; 6, "ENXIO"; 7, "E2BIG";
    8, "ENOEXEC"; 9, "EBADF"; 10, "ECHILD"; 11, "EAGAIN"; 12, "ENOMEM"; 13, "EACCES";
    14, "EFAULT"; 15, "ENOTBLK"; 16, "EBUSY"; 17, "EEXIST"; 18, "EXDEV"; 19, "ENODEV";
    20, "ENOTDIR"; 21, "EISDIR"; 22, "EINVAL"; 23, "ENFILE"; 24, "EMFILE"; 25, "ENOTTY";
    26, "ETXTBSY"; 27, "EFBIG"; 28, "ENOSPC"; 29, "ESPIPE"; 30, "EROFS"; 31, "EMLINK";
    32, "EPIPE"; 33, "EDOM"; 34, "ERANGE"; 35, "EDEADLK"; 36, "ENAMETOOLONG"; 37, "ENOLCK";
    38, "ENOSYS"; 39, "ENOTEMPTY"; 40, "ELOOP"; 42, "ENOMSG"; 43, "EIDRM"; 44, "ECHRNG";
    45, "EL2NSYNC"; 46, "EL3HLT"; 47, "EL3RST"; 48, "ELNRNG"; 49, "EUNATCH"; 50, "ENOCSI";
    51, "EL2HLT"; 52, "EBADE"; 53, "EBADR"; 54, "EXFULL"; 55, "ENOANO"; 56, "EBADRQC";
    57, "EBADSLT"; 59, "EBFONT"; 60, "ENOSTR"; 61, "ENODATA"; 62, "ETIME"; 63, "ENOSR";
    64, "ENONET"; 65, "ENOPKG"; 66, "EREMOTE"; 67, "ENOLINK"; 68, "EADV"; 69, "ESRMNT";
    70, "ECOMM"; 71, "EPROTO"; 72, "EMULTIHOP"; 73, "EDOTDOT"; 74, "EBADMSG"; 75, "EOVERFLOW";
    76, "ENOTUNIQ"; 77, "EBADFD"; 78, "EREMCHG"; 79, "ELIBACC"; 80, "ELIBBAD"; 81, "ELIBSCN";
    82, "ELIBMAX"; 83, "ELIBEXEC"; 84, "EILSEQ"; 85, "ERESTART"; 86, "ESTRPIPE"; 87, "EUSERS";
    88, "ENOTSOCK"; 89, "EDESTADDRREQ"; 90, "EMSGSIZE"; 91, "EPROTOTYPE"; 92, "ENOPROTOOPT";
    93, "EPROTONOSUPPORT"; 94, "ESOCKTNOSUPPORT"; 95, "EOPNOTSUPP"; 96, "EPFNOSUPPORT";
    97, "EAFNOSUPPORT"; 98, "EADDRINUSE"; 99, "EADDRNOTAVAIL"; 100, "ENETDOWN";
    101, "ENETUNREACH"; 102, "ENETRESET"; 103, "ECONNABORTED"; 104, "ECONNRESET"; 105, "ENOBUFS";
    106, "EISCONN"; 107, "ENOTCONN"; 108, "ESHUTDOWN"; 109, "ETOOMANYREFS"; 110, "ETIMEDOUT";
    111, "ECONNREFUSED"; 112, "EHOSTDOWN"; 113, "EHOSTUNREACH"; 114, "EALREADY";
    115, "EINPROGRESS"; 116, "ESTALE"; 117, "EUCLEAN"; 118, "ENOTNAM"; 119, "ENAVAIL";
    120, "EISNAM"; 121, "EREMOTEIO"; 122, "EDQUOT"; 123, "ENOMEDIUM"; 124, "EMEDIUMTYPE";
    125, "ECANCELED"; 126, "ENOKEY"; 127, "EKEYEXPIRED"; 128, "EKEYREVOKED"; 129, "EKEYREJECTED";
    130, "EOWNERDEAD"; 131, "ENOTRECOVERABLE"; 132, "ERFKILL"; 133, "EHWPOISON";
    11, "EWOULDBLOCK"; 35, "EDEADLOCK"; 95, "ENOTSUP";
  ]

let restart_codes = [
    512, "ERESTARTSYS"; 513, "ERESTARTNOINTR"; 514, "ERESTARTNOHAND"; 516, "ERESTART_RESTARTBLOCK";
  ]

(* Whether a call returned one of the four codes. *)
let restarts value = List.exists (fun (code, _) -> value = Int64.of_int (- code)) restart_codes

let error_name number =
  match List.assoc_opt number (errors @ restart_codes) with
  | Some name -> name
  | None -> Printf.sprintf "E%d" number

let error_number name =
  Option.map fst (List.find_opt (fun (_, known) -> known = name) errors)

(* Signals 32 to 64 have no name of the kernel's: SIG32. *)
let signals = [|
    "SIGHUP"; "SIGINT"; "SIGQUIT"; "SIGILL"; "SIGTRAP"; "SIGABRT"; "SIGBUS"; "SIGFPE"; "SIGKILL";
    "SIGUSR1"; "SIGSEGV"; "SIGUSR2"; "SIGPIPE"; "SIGALRM"; "SIGTERM"; "SIGSTKFLT"; "SIGCHLD";
    "SIGCONT"; "SIGSTOP"; "SIGTSTP"; "SIGTTIN"; "SIGTTOU"; "SIGURG"; "SIGXCPU"; "SIGXFSZ";
    "SIGVTALRM"; "SIGPROF"; "SIGWINCH"; "SIGIO"; "SIGPWR"; "SIGSYS";
  |]

let signal_name number =
  if number >= 1 && number <= Array.length signals then signals.(number - 1)
  else Printf.sprintf "SIG%d" number

let signal_number name =
  List.find_opt (fun number -> signal_name number = name) (List.init 64 succ)
