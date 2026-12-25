//! The store by processes: each step is a new process that opens the store again.
//!
//! This program is also `cas-test-tool`. A case starts the program again on its own name, with the
//! arguments of the tool after `--`, and `case` then runs the tool in place of the case. The
//! process has the tool's exit status and standard error; its standard output goes to a file, since
//! the test harness writes on the real one.

#[allow(dead_code)] // `main`: this program has the harness's.
#[path = "../src/tool.rs"]
mod tool;

use std::collections::BTreeMap;
use std::ffi::{CStr, CString, OsString, c_char, c_int, c_ulong, c_void};
use std::fs::{self, File, FileTimes, Permissions};
use std::io::{self, BufRead, BufReader, PipeWriter, Read, Write};
use std::os::unix::{ffi::OsStrExt, fs::{FileTypeExt, MetadataExt, PermissionsExt}};
use std::os::unix::process::{CommandExt, ExitStatusExt};
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::{Mutex, atomic::{AtomicBool, AtomicUsize, Ordering::SeqCst}};
use std::time::{Duration, UNIX_EPOCH};

const EMPTY_BLOB: &str = "b3:af1349b9f5f9a1a6a0404dea36dcc9499bcb25c9adc112b7cc9a93cae41f3262";
const FIXTURE: &[u8] = b"original blob\n";

// ---- Linux

const CLONE_NEWNS: c_int = 0x0002_0000;
const CLONE_NEWUSER: c_int = 0x1000_0000;
const MS_BIND: c_ulong = 0x1000;
const MS_REC: c_ulong = 0x4000;
const MS_PRIVATE: c_ulong = 0x4_0000;
const PR_SET_PDEATHSIG: c_int = 1;
const RTLD_NEXT: *mut c_void = -1isize as *mut c_void;
const SIGKILL: c_int = 9;
const SIGSTOP: c_int = 19;
const WUNTRACED: c_int = 2;

unsafe extern "C" {
    fn dlsym(handle: *mut c_void, name: *const c_char) -> *mut c_void;
    fn getegid() -> u32;
    fn geteuid() -> u32;
    fn getppid() -> c_int;
    fn mount(source: *const c_char, target: *const c_char, kind: *const c_char, flags: c_ulong, data: *const c_void) -> c_int;
    fn prctl(option: c_int, ...) -> c_int;
    fn raise(signal: c_int) -> c_int;
    fn umask(mask: u32) -> u32;
    fn unshare(flags: c_int) -> c_int;
    fn waitpid(pid: c_int, status: *mut c_int, options: c_int) -> c_int;
}

// ---- The calls by which the store publishes
//
// This program defines the C library's functions that the store publishes with, so that a process
// can stop itself before the Nth of them: an instant that is a place in the publication, which
// neither the load of the machine nor the speed of its disk moves. Each definition counts, then
// calls the C library's own.

static COUNTING: AtomicBool = AtomicBool::new(false);
static COUNTED: AtomicUsize = AtomicUsize::new(0);
/// The number of calls before the one to stop at. `usize::MAX`: none, and the calls are listed.
static STOP_BEFORE: AtomicUsize = AtomicUsize::new(usize::MAX);
static CALLS: Mutex<Vec<String>> = Mutex::new(Vec::new());

fn publication_call(describe: impl FnOnce() -> String) {
    if !COUNTING.load(SeqCst) { return; }
    let n = COUNTED.fetch_add(1, SeqCst);
    let stop = STOP_BEFORE.load(SeqCst);
    if stop == usize::MAX { CALLS.lock().unwrap().push(describe()); }
    if stop == n { unsafe { raise(SIGSTOP); } }
}

fn text(path: *const c_char) -> String { unsafe { CStr::from_ptr(path) }.to_string_lossy().into_owned() }

macro_rules! counted {
    ($name:ident($($arg:ident: $type:ty),*) -> $result:ty, $describe:expr) => {
        #[unsafe(no_mangle)]
        unsafe extern "C" fn $name($($arg: $type),*) -> $result {
            static NEXT: AtomicUsize = AtomicUsize::new(0);
            publication_call(|| $describe);
            let mut next = NEXT.load(SeqCst);
            if next == 0 {
                let name = concat!(stringify!($name), "\0");
                next = unsafe { dlsym(RTLD_NEXT, name.as_ptr().cast()) } as usize;
                if next == 0 { std::process::abort(); }
                NEXT.store(next, SeqCst);
            }
            // The C library's function of this name has this type.
            let next: unsafe extern "C" fn($($type),*) -> $result = unsafe { std::mem::transmute(next) };
            unsafe { next($($arg),*) }
        }
    };
}

counted!(write(fd: c_int, bytes: *const c_void, size: usize) -> isize, "write".to_owned());
counted!(fsync(fd: c_int) -> c_int, "fsync".to_owned());
counted!(mkdir(path: *const c_char, mode: u32) -> c_int, format!("mkdir {}", text(path)));
counted!(unlink(path: *const c_char) -> c_int, format!("unlink {}", text(path)));
counted!(linkat(from_dir: c_int, from: *const c_char, to_dir: c_int, to: *const c_char, flags: c_int) -> c_int,
    format!("link {}", text(to)));

// ---- This program as the tool

/// What a process does before it is the tool. Its text is the second argument after `--`.
enum Before {
    Nothing,
    /// Say `ready`, then wait for the end of the standard input.
    Gate,
    /// Write what this process sees of a file, beside the output.
    See(PathBuf),
    /// List the publication calls beside the output.
    ListCalls,
    /// Stop before this call, counted from 0.
    StopBefore(usize),
}

impl Before {
    fn argument(&self) -> OsString {
        match self {
            Self::Nothing => "nothing".into(),
            Self::Gate => "gate".into(),
            Self::See(path) => { let mut s = OsString::from("see="); s.push(path); s }
            Self::ListCalls => "list-calls".into(),
            Self::StopBefore(n) => format!("stop-before={n}").into(),
        }
    }

    fn parse(argument: &str) -> Self {
        match (argument, argument.split_once('=')) {
            ("nothing", _) => Self::Nothing,
            ("gate", _) => Self::Gate,
            ("list-calls", _) => Self::ListCalls,
            (_, Some(("see", path))) => Self::See(path.into()),
            (_, Some(("stop-before", n))) => Self::StopBefore(n.parse().unwrap()),
            _ => panic!("unknown start of the tool: {argument}"),
        }
    }
}

fn beside(output: &Path, what: &str) -> PathBuf { output.with_extension(what) }

fn be_the_tool(output: &Path, before: Before, args: &[OsString]) -> c_int {
    let out = File::create_new(output).unwrap();
    match &before {
        Before::Nothing => {}
        Before::Gate => {
            let mut real = io::stdout().lock();
            // The harness has begun a line with the name of the case.
            writeln!(real, "\nready").unwrap();
            real.flush().unwrap();
            io::stdin().read_to_end(&mut Vec::new()).unwrap();
        }
        Before::See(path) => {
            let stat = fs::symlink_metadata(path).unwrap();
            let kind = if stat.file_type().is_char_device() { "character-device" }
                else if stat.is_file() { "file" } else { "other" };
            let seen = format!("{kind} {}:{}:{:o}", stat.uid(), stat.gid(), stat.mode() & 0o7777);
            fs::write(beside(output, "seen"), seen).unwrap();
        }
        Before::ListCalls => COUNTING.store(true, SeqCst),
        Before::StopBefore(n) => {
            STOP_BEFORE.store(*n, SeqCst);
            COUNTING.store(true, SeqCst);
        }
    }
    let code = tool::tool(args, out);
    COUNTING.store(false, SeqCst);
    if let Before::ListCalls = before {
        fs::write(beside(output, "calls"), CALLS.lock().unwrap().join("\n")).unwrap();
    }
    if code == std::process::ExitCode::SUCCESS { 0 } else { 1 }
}

// ---- A case and the processes it starts

/// Run a case in a new directory of its own; or be the tool, in a process that a case started.
/// `name` is the name of the calling test: its processes are started on it.
fn case(name: &'static str, body: impl FnOnce(&Case)) {
    let mut args = std::env::args_os().skip_while(|arg| arg != "--").skip(1);
    if let Some(output) = args.next() {
        let before = Before::parse(args.next().unwrap().to_str().unwrap());
        let args: Vec<_> = args.collect();
        std::process::exit(be_the_tool(Path::new(&output), before, &args));
    }
    // As the caller's mask, whatever it is, must change nothing: a strict one, always the same.
    unsafe { umask(0o077); }
    let here = std::env::current_dir().unwrap();
    let dir = (0u32..).map(|n| here.join(format!(".cas-process-{}-{n}", std::process::id())))
        .find(|dir| match fs::create_dir(dir) {
            Ok(()) => true,
            Err(e) if e.kind() == io::ErrorKind::AlreadyExists => false,
            Err(e) => panic!("cannot create {}: {e}", dir.display()),
        }).unwrap();
    let case = Case { name, dir, outputs: AtomicUsize::new(0) };
    body(&case);
}

struct Case { name: &'static str, dir: PathBuf, outputs: AtomicUsize }

impl Drop for Case {
    fn drop(&mut self) {
        // A read-only tree must be given its write bits back before it can be removed.
        fn open(dir: &Path) -> io::Result<()> {
            fs::set_permissions(dir, Permissions::from_mode(0o700))?;
            for entry in fs::read_dir(dir)? {
                let entry = entry?;
                if entry.file_type()?.is_dir() { open(&entry.path())?; }
            }
            Ok(())
        }
        let removed = open(&self.dir).and_then(|()| fs::remove_dir_all(&self.dir));
        if !std::thread::panicking() { removed.unwrap(); }
    }
}

/// A user namespace of the process's own, where the user and the group of the test are these.
#[derive(Clone, Copy)]
struct Namespace<'a> {
    uid: u32,
    gid: u32,
    /// With a mount namespace too, where the first file is mounted on the second.
    mounted: Option<(&'a CStr, &'a Path)>,
}

struct Running {
    /// Not waited for until `finish`, so its number is its own as long as this value lives.
    child: Child,
    what: String,
    output: PathBuf,
}

impl Drop for Running {
    fn drop(&mut self) {
        // After `finish` this does nothing: a `Child` that was waited for is never signalled.
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}

#[derive(Debug)]
struct Done { what: String, output: PathBuf, code: Option<i32>, signal: Option<i32>, stdout: Vec<u8>, stderr: String }

impl Running {
    fn finish(mut self) -> Done {
        let status = self.child.wait().unwrap();
        // Standard error is a file: nothing had to read it meanwhile.
        let stderr = fs::read(beside(&self.output, "stderr")).unwrap();
        // The tool creates the file first: without it, this process was never the tool.
        let stdout = fs::read(&self.output).unwrap_or_else(|e| panic!("{} was not the tool: {e}", self.what));
        Done {
            what: self.what.clone(), output: self.output.clone(), code: status.code(), signal: status.signal(),
            stdout, stderr: String::from_utf8_lossy(&stderr).into_owned(),
        }
    }

    /// Wait until the process has stopped itself, and fail if it ended instead.
    fn wait_until_stopped(&self) {
        let pid = self.child.id() as c_int;
        let mut status = 0;
        let got = unsafe { waitpid(pid, &mut status, WUNTRACED) };
        assert_eq!(got, pid, "{}: {}", self.what, io::Error::last_os_error());
        assert!(status & 0xff == 0x7f && status >> 8 == SIGSTOP,
            "{}: ended before the instant of the kill (wait status {status:#x})", self.what);
    }
}

impl Done {
    #[track_caller]
    fn accepted(self) -> Self {
        assert_eq!(self.code, Some(0), "{} failed: {self:?}", self.what);
        self
    }

    /// The tool's own failure, and not a panic or a signal; and its diagnostic names `expected`.
    #[track_caller]
    fn rejected(self, expected: &str) -> Self {
        assert_eq!(self.code, Some(1), "{} did not fail as the tool does: {self:?}", self.what);
        assert!(self.stderr.contains(expected), "missing diagnostic for {expected}: {self:?}");
        self
    }

    #[track_caller]
    fn line(self) -> String {
        let done = self.accepted();
        let text = std::str::from_utf8(&done.stdout).unwrap();
        let line = text.strip_suffix('\n').unwrap_or_else(|| panic!("expected one line: {done:?}"));
        assert!(!line.is_empty() && !line.contains('\n'), "expected one line: {done:?}");
        line.to_owned()
    }

    fn beside(&self, what: &str) -> String { fs::read_to_string(beside(&self.output, what)).unwrap() }
}

macro_rules! args { ($($arg:expr),*) => { &[$(OsString::from($arg)),*] as &[OsString] } }

impl Case {
    fn path(&self, name: &str) -> PathBuf { self.dir.join(name) }

    fn start(&self, before: Before, stdin: Stdio, stdout: Stdio, namespace: Option<Namespace>, args: &[OsString]) -> Running {
        let output = self.path(&format!("output-{}", self.outputs.fetch_add(1, SeqCst)));
        let mut command = Command::new(std::env::current_exe().unwrap());
        command.args(["--exact", self.name, "--test-threads=1", "--nocapture", "--"])
            .arg(&output).arg(before.argument()).args(args)
            .stdin(stdin).stdout(stdout).stderr(File::create_new(beside(&output, "stderr")).unwrap());
        let mut enter = namespace.map(Enter::prepare);
        let parent = std::process::id() as c_int;
        // Between fork and exec: system calls only, on what was allocated before.
        unsafe {
            command.pre_exec(move || {
                if let Some(enter) = &mut enter { enter.enter()?; }
                // The process does not outlive the test, even stopped. Set last: a change of
                // credentials clears it.
                check(prctl(PR_SET_PDEATHSIG, SIGKILL as c_ulong))?;
                if getppid() != parent { return Err(io::Error::from_raw_os_error(3)); }
                Ok(())
            });
        }
        let what = format!("{args:?}");
        let child = command.spawn().unwrap_or_else(|e| panic!("cannot start {what}: {e}; {}",
            fs::read_to_string(beside(&output, "stderr")).unwrap()));
        Running { child, what, output }
    }

    fn tool(&self, args: &[OsString]) -> Done {
        self.start(Before::Nothing, Stdio::null(), Stdio::null(), None, args).finish()
    }

    /// Run the tool once for each list of arguments, all released at once when all are ready.
    fn together(&self, runs: &[&[OsString]]) -> Vec<Done> {
        let (gate, release): (_, PipeWriter) = io::pipe().unwrap();
        let mut running: Vec<_> = runs.iter().map(|args|
            self.start(Before::Gate, gate.try_clone().unwrap().into(), Stdio::piped(), None, args)).collect();
        for process in &mut running {
            let said = BufReader::new(process.child.stdout.take().unwrap()).lines()
                .map(|line| line.unwrap()).any(|line| line == "ready");
            assert!(said, "{} did not reach the gate", process.what);
        }
        drop(release);
        running.into_iter().map(Running::finish).collect()
    }

    fn create(&self, name: &str) -> PathBuf {
        let root = self.path(name);
        self.tool(args!["create", &root, "1", "b3", "none"]).accepted();
        root
    }

    #[track_caller]
    fn put(&self, root: &Path, file: &Path) -> String { self.tool(args!["put-blob", root, file]).line() }
    #[track_caller]
    fn import(&self, root: &Path, dir: &Path) -> String { self.tool(args!["import", root, dir]).line() }
    fn read(&self, root: &Path, reference: &str) -> Done { self.tool(args!["read", root, reference]) }
    fn verify(&self, root: &Path, mode: &str) -> Done { self.tool(args!["verify", root, mode]) }

    fn file(&self, name: &str, bytes: &[u8], mode: u32) -> PathBuf {
        let path = self.path(name);
        fs::write(&path, bytes).unwrap();
        fs::set_permissions(&path, Permissions::from_mode(mode)).unwrap();
        path
    }

    fn directory(&self, name: &str) -> PathBuf {
        let path = self.path(name);
        fs::create_dir(&path).unwrap();
        fs::set_permissions(&path, Permissions::from_mode(0o755)).unwrap();
        path
    }

    /// The directory `fixture` and its one file.
    fn fixture(&self) -> (PathBuf, PathBuf) { (self.directory("fixture"), self.file("fixture/file", FIXTURE, 0o644)) }
}

fn check(result: c_int) -> io::Result<()> {
    if result == 0 { Ok(()) } else { Err(io::Error::last_os_error()) }
}

/// What a process needs to enter a namespace, allocated before the fork.
struct Enter { files: [(&'static str, String); 3], mounted: Option<(CString, CString)> }

impl Enter {
    fn prepare(namespace: Namespace) -> Self {
        let (uid, gid) = unsafe { (geteuid(), getegid()) };
        Self {
            files: [
                ("/proc/self/setgroups", "deny".to_owned()),
                ("/proc/self/uid_map", format!("{} {uid} 1\n", namespace.uid)),
                ("/proc/self/gid_map", format!("{} {gid} 1\n", namespace.gid)),
            ],
            mounted: namespace.mounted.map(|(source, target)|
                (source.to_owned(), CString::new(target.as_os_str().as_bytes()).unwrap())),
        }
    }

    /// Each step says on standard error what it is, so that the one that failed is the last.
    fn enter(&mut self) -> io::Result<()> {
        let say = |step: &[u8]| { let _ = io::stderr().write_all(step); };
        say(b"new user namespace\n");
        let mounts = if self.mounted.is_some() { CLONE_NEWNS } else { 0 };
        check(unsafe { unshare(CLONE_NEWUSER | mounts) })?;
        for (path, content) in &self.files {
            say(path.as_bytes());
            say(b"\n");
            // One write: the kernel takes a map whole.
            let written = File::options().write(true).open(path)?.write(content.as_bytes())?;
            if written != content.len() { return Err(io::Error::from_raw_os_error(5)); }
        }
        if let Some((source, target)) = &self.mounted {
            let none = std::ptr::null();
            say(b"private mounts\n");
            check(unsafe { mount(none, c"/".as_ptr(), none, MS_REC | MS_PRIVATE, none.cast()) })?;
            say(b"bind mount\n");
            check(unsafe { mount(source.as_ptr(), target.as_ptr(), none, MS_BIND, none.cast()) })?;
        }
        Ok(())
    }
}

// ---- The store's files

fn id(reference: &str) -> &str { reference.rsplit_once(',').unwrap().1 }

fn object(root: &Path, reference: &str) -> PathBuf {
    let kind = reference.split_once(',').unwrap().0;
    let id = id(reference);
    root.join("objects").join(kind).join(&id["b3:".len()..][..2]).join(id)
}

/// Change the last bit of a file, in place. Returns the damaged bytes.
fn flip(path: &Path) -> Vec<u8> {
    let mut bytes = fs::read(path).unwrap();
    *bytes.last_mut().unwrap() ^= 1;
    fs::set_permissions(path, Permissions::from_mode(0o600)).unwrap();
    let inode = fs::metadata(path).unwrap().ino();
    fs::write(path, &bytes).unwrap();
    assert_eq!(fs::metadata(path).unwrap().ino(), inode);
    bytes
}

fn list(dir: &Path) -> Vec<PathBuf> {
    let mut paths: Vec<_> = fs::read_dir(dir).unwrap().map(|entry| entry.unwrap().path()).collect();
    paths.sort();
    paths
}

/// The contents of every file of the quarantine.
fn quarantine(root: &Path) -> Vec<Vec<u8>> {
    list(&root.join("quarantine")).iter().map(|path| fs::read(path).unwrap()).collect()
}

// ---- The cases of process.sh

#[test]
fn flipped_blob_tree_and_dedup_repair() {
    case("flipped_blob_tree_and_dedup_repair", |t| {
        assert_eq!(t.tool(args!["hash-blob"]).line(), EMPTY_BLOB);
        let (dir, file) = t.fixture();
        let store = t.create("damaged");
        let blob = t.put(&store, &file);
        let tree = t.import(&store, &dir);
        assert!(blob.starts_with("blob,") && tree.starts_with("tree,"), "{blob} {tree}");
        let mut damaged = Vec::new();
        for (reference, tree) in [(&blob, false), (&tree, true)] {
            let path = object(&store, reference);
            let bad = flip(&path);
            t.read(&store, reference).rejected(id(reference));
            t.verify(&store, "check").rejected(id(reference));
            assert_eq!(fs::read(&path).unwrap(), bad, "a read or a check changed the damaged object");
            let repaired = if tree { t.import(&store, &dir) } else { t.put(&store, &file) };
            assert_eq!(&repaired, reference);
            damaged.push(bad);
            let kept = quarantine(&store);
            assert!(kept.len() == damaged.len() && damaged.iter().all(|bad| kept.contains(bad)),
                "quarantine did not preserve the damaged bytes");
            t.verify(&store, "check").accepted();
        }
    });
}

#[test]
fn dedup_rechecks_old_corrupt_copy() {
    case("dedup_rechecks_old_corrupt_copy", |t| {
        let (_, file) = t.fixture();
        let store = t.create("old");
        let blob = t.put(&store, &file);
        let bad = flip(&object(&store, &blob));
        // No read and no check of the damaged store before the deduplication hit.
        assert_eq!(t.put(&store, &file), blob);
        assert_eq!(quarantine(&store), [bad]);
        t.verify(&store, "check").accepted();
    });
}

#[test]
fn competing_repairs_preserve_one_damaged_copy() {
    case("competing_repairs_preserve_one_damaged_copy", |t| {
        let (_, file) = t.fixture();
        let store = t.create("race");
        let blob = t.put(&store, &file);
        let bad = flip(&object(&store, &blob));
        let mut notices = 0;
        for repair in t.together(&[args!["put-blob", &store, &file]; 8]) {
            if !repair.stderr.is_empty() {
                assert!(repair.stderr.contains(id(&blob)), "{repair:?}");
                notices += 1;
            }
            assert_eq!(repair.line(), blob);
        }
        assert_eq!(notices, 1, "repairs that say that they moved the damaged copy");
        assert_eq!(quarantine(&store), [bad]);
        t.verify(&store, "check").accepted();
    });
}

#[test]
fn explicit_quarantine_and_missing_reference() {
    case("explicit_quarantine_and_missing_reference", |t| {
        let (dir, file) = t.fixture();
        let store = t.create("scrub");
        t.import(&store, &dir);
        // The import published the file's blob: this only names it.
        let blob = t.put(&store, &file);
        let path = object(&store, &blob);
        let bad = flip(&path);
        t.verify(&store, "quarantine").rejected(id(&blob));
        assert!(!path.exists(), "the damaged object is still in place");
        assert_eq!(quarantine(&store), [bad]);
        // The tree still references the blob that is no longer there.
        t.verify(&store, "check").rejected(id(&blob));
        assert_eq!(t.put(&store, &file), blob);
        t.verify(&store, "check").accepted();
        let leftover = store.join("tmp/leftover");
        fs::write(&leftover, b"").unwrap();
        t.verify(&store, "check").rejected("leftover");
        assert!(leftover.is_file(), "a check removed a temporary file");
        fs::remove_file(&leftover).unwrap();
        t.verify(&store, "check").accepted();
    });
}

#[test]
fn overlapping_process_writers() {
    case("overlapping_process_writers", |t| {
        let store = t.create("shared");
        // Most of the two directories is common, so that the writers meet on the same objects.
        let mut sources = Vec::new();
        for (name, unique) in [("a", "A\n"), ("b", "B\n")] {
            let mut files = BTreeMap::from([
                ("common".to_owned(), FIXTURE.to_vec()), ("unique".to_owned(), unique.into()),
            ]);
            files.extend((0..32).map(|i| (format!("shared{i}"), format!("shared object {i}\n").into_bytes())));
            let dir = t.directory(name);
            for (file, bytes) in &files { t.file(&format!("{name}/{file}"), bytes, 0o644); }
            sources.push((dir, files));
        }
        let (a, b) = (args!["import", &store, &sources[0].0], args!["import", &store, &sources[1].0]);
        let references: Vec<_> = t.together(&[a, b, a, b, a, b, a, b]).into_iter().map(Done::line).collect();
        t.verify(&store, "check").accepted();
        for (i, (dir, files)) in sources.iter().enumerate() {
            let reference = &references[i];
            assert!(references.iter().skip(i).step_by(2).all(|other| other == reference), "{references:?}");
            let out = dir.with_extension("out");
            t.tool(args!["materialize", &store, reference, &out, "writable"]).accepted();
            let restored: BTreeMap<_, _> = list(&out).iter().map(|path|
                (path.file_name().unwrap().to_str().unwrap().to_owned(), fs::read(path).unwrap())).collect();
            assert_eq!(&restored, files);
        }
        assert_ne!(references[0], references[1]);
        t.verify(&store, "check").accepted();
    });
}

/// The owner and the group of a file are what a process sees of them, through the maps of its user
/// namespace. One file seen from namespaces with different maps has another owner or another group
/// in each, with neither a privilege nor subordinate ids. The file is then always the process's own,
/// so a file of the host's root, which always has the same bytes, is mounted in its place for an owner
/// who is not the process: the test must not run as that root. Where such a namespace is refused,
/// this case fails.
#[test]
fn import_ignores_owner_and_group() {
    case("import_ignores_owner_and_group", |t| {
        let store = t.create("ownership");
        let dir = t.directory("owner-source");
        let file = t.file("owner-source/file", b"unchanged\n", 0o644);
        let expected = t.import(&store, &dir);
        for (uid, gid) in [(0, 0), (1, 0), (0, 1)] {
            let import = t.start(Before::See(file.clone()), Stdio::null(), Stdio::null(),
                Some(Namespace { uid, gid, mounted: None }), args!["import", &store, &dir]).finish();
            assert_eq!(import.beside("seen"), format!("file {uid}:{gid}:644"));
            assert_eq!(import.line_after_namespace(), expected, "owner {uid}, group {gid}");
        }

        // The uid of a user whom the namespace does not map, whoever it is.
        const UNMAPPED: u32 = 65534;
        t.file("owner-source/file", b"Linux\n", 0o644);
        let expected = t.import(&store, &dir);
        t.file("owner-source/file", b"under the mount\n", 0o644);
        let import = t.start(Before::See(file.clone()), Stdio::null(), Stdio::null(),
            Some(Namespace { uid: 0, gid: 0, mounted: Some((c"/proc/sys/kernel/ostype", &file)) }),
            args!["import", &store, &dir]).finish();
        assert_eq!(import.beside("seen"), format!("file {UNMAPPED}:{UNMAPPED}:444"), "is this test run as root?");
        assert_eq!(import.line_after_namespace(), expected, "the owner is not the process");
    });
}

/// A user namespace cannot create a device. It can mount one that exists on a file, in a mount
/// namespace of its own. Where such a namespace is refused, this case fails.
#[test]
fn import_rejects_character_device() {
    case("import_rejects_character_device", |t| {
        let store = t.create("devices");
        let dir = t.directory("device-source");
        t.directory("device-source/nested");
        let device = t.file("device-source/nested/device", b"", 0o644);
        let import = t.start(Before::See(device.clone()), Stdio::null(), Stdio::null(),
            Some(Namespace { uid: 0, gid: 0, mounted: Some((c"/dev/null", &device)) }), args!["import", &store, &dir]).finish();
        let seen = import.beside("seen");
        assert!(seen.starts_with("character-device "), "{seen}");
        let import = import.rejected("special files cannot be imported:").rejected("device-source/nested/device");
        assert!(import.stdout.is_empty(), "{import:?}");
    });
}

/// The kill falls at 32 instants of the import of a forest, each a number of publication calls.
///
/// An import that runs to its end lists its calls. The calls from one subtree's link to the next
/// one's are the publication of one subtree, so instant `i` is call `i` of that stretch (from the
/// start again if it is shorter), in the subtree that a fixed seed chooses: between them the
/// instants fall before every call of a publication. The process stops itself there; the test sees
/// from the kernel that its child is stopped, and neither ended nor further, then kills it.
#[test]
fn seeded_sigkill_during_publication() {
    const SUBTREES: usize = 8;
    const INSTANTS: usize = 32;
    case("seeded_sigkill_during_publication", |t| {
        let (_, file) = t.fixture();
        let forest = t.directory("forest");
        for i in 0..SUBTREES {
            t.directory(&format!("forest/d{i}"));
            t.file(&format!("forest/d{i}/data"), format!("{i}\n").as_bytes(), 0o644);
        }
        let start = |root: &Path, before| {
            t.start(before, Stdio::null(), Stdio::null(), None, args!["import", root, &forest])
        };

        let whole = t.create("whole");
        t.put(&whole, &file);
        let import = start(&whole, Before::ListCalls).finish().accepted();
        let calls = import.beside("calls");
        let calls: Vec<_> = calls.lines().collect();
        let links: Vec<_> = (0..calls.len())
            .filter(|&n| calls[n].starts_with("link ") && calls[n].contains("/objects/tree/")).collect();
        assert_eq!(links.len(), SUBTREES + 1, "the links of the subtrees and of the forest: {calls:#?}");
        let longest = links.windows(2).take(SUBTREES - 1).map(|pair| pair[1] - pair[0]).max().unwrap();
        assert!(longest <= INSTANTS, "{INSTANTS} instants do not cover the {longest} calls of a subtree");

        let mut seed = 1709;
        let mut with_leftovers = 0;
        for i in 0..INSTANTS {
            seed = (seed * 25173 + 13849) % 65536;
            // The low bits of this generator repeat with a short period: use the high ones.
            let subtree = (seed >> 8) % (SUBTREES - 1);
            let instant = links[subtree] + 1 + i % (links[subtree + 1] - links[subtree]);
            let context = format!("instant {i}: before call {instant}, {}", calls[instant]);
            let root = t.create(&format!("crash-{i}"));
            let acknowledged = t.put(&root, &file);

            let mut import = start(&root, Before::StopBefore(instant));
            import.wait_until_stopped();
            let shards = list(&root.join("objects/tree"));
            let visible: usize = shards.iter().map(|shard| list(shard).len()).sum();
            assert_eq!(visible, subtree + 1, "subtrees published, {context}");
            import.child.kill().unwrap();
            let import = import.finish();
            assert_eq!(import.signal, Some(SIGKILL), "{context}: {import:?}");
            assert!(import.stdout.is_empty(), "acknowledged, {context}: {import:?}");

            assert_eq!(t.read(&root, &acknowledged).accepted().stdout, FIXTURE, "{context}");
            // Check before removing the leftovers, then again: a legitimate report of a temporary
            // file must not hide a corrupt object or a missing reference.
            let leftovers = list(&root.join("tmp"));
            if !leftovers.is_empty() {
                with_leftovers += 1;
                let mut report = t.verify(&root, "check");
                for path in &leftovers {
                    report = report.rejected(path.file_name().unwrap().to_str().unwrap());
                    fs::remove_file(path).unwrap();
                }
            }
            let checked = t.verify(&root, "check");
            assert_eq!(checked.code, Some(0), "{context}: {checked:?}");
        }
        assert!(0 < with_leftovers && with_leftovers < INSTANTS,
            "{with_leftovers} of {INSTANTS} instants left a temporary file");
    });
}

impl Done {
    /// The line of a process that entered a namespace: its standard error has only the steps.
    #[track_caller]
    fn line_after_namespace(self) -> String {
        assert!(!self.stderr.contains("error"), "{self:?}");
        self.line()
    }
}

// ---- The cases of source-replay.sh

/// The testkit's own tree: each file with its bytes and the mode that the test gives it. Only the
/// owner's execute bit counts, so `plain` has the others.
const TREE: [(&str, &[u8], u32); 4] = [
    ("nested/deeper/program", include_bytes!("fixtures/tree/nested/deeper/program"), 0o700),
    ("nested/plain", include_bytes!("fixtures/tree/nested/plain"), 0o644),
    ("plain", include_bytes!("fixtures/tree/plain"), 0o655),
    ("program", include_bytes!("fixtures/tree/program"), 0o744),
];
const TREE_DIRECTORIES: [&str; 3] = ["", "nested", "nested/deeper"];

fn source_tree(t: &Case) -> PathBuf {
    for dir in TREE_DIRECTORIES { t.directory(Path::new("source").join(dir).to_str().unwrap()); }
    for (name, bytes, mode) in TREE { t.file(&format!("source/{name}"), bytes, mode); }
    t.path("source")
}

/// Every path below a directory, itself included, with its permission bits and a file's bytes.
fn walk(root: &Path) -> BTreeMap<String, (u32, Option<Vec<u8>>)> {
    let mut found = BTreeMap::new();
    let mut pending = vec![root.to_owned()];
    while let Some(path) = pending.pop() {
        let stat = fs::symlink_metadata(&path).unwrap();
        let bytes = if stat.is_dir() { pending.extend(list(&path)); None } else {
            assert!(stat.is_file(), "neither a file nor a directory: {}", path.display());
            Some(fs::read(&path).unwrap())
        };
        let name = path.strip_prefix(root).unwrap().to_str().unwrap().to_owned();
        found.insert(name, (stat.mode() & 0o7777, bytes));
    }
    found
}

#[test]
fn source_round_trip_modes_and_mtime() {
    case("source_round_trip_modes_and_mtime", |t| {
        let source = source_tree(t);
        let store = t.create("store");
        let reference = t.import(&store, &source);
        for (mode, write) in [("writable", 0o200), ("readonly", 0)] {
            let dest = t.path(mode);
            t.tool(args!["materialize", &store, &reference, &dest, mode]).accepted();
            let mut expected: BTreeMap<_, _> = TREE_DIRECTORIES.into_iter()
                .map(|dir| (dir.to_owned(), (0o555 | write, None))).collect();
            for (name, bytes, mode) in TREE {
                let execute = if mode & 0o100 != 0 { 0o111 } else { 0 };
                expected.insert(name.to_owned(), (0o444 | execute | write, Some(bytes.to_vec())));
            }
            assert_eq!(walk(&dest), expected, "{mode}");
        }
        let writable = t.path("writable");
        let time = UNIX_EPOCH + Duration::from_secs(123_456_789);
        for (name, ..) in TREE {
            let file = File::options().write(true).open(writable.join(name)).unwrap();
            file.set_times(FileTimes::new().set_accessed(time).set_modified(time)).unwrap();
            assert_eq!(file.metadata().unwrap().modified().unwrap(), time);
        }
        assert_eq!(t.import(&store, &writable), reference);
    });
}

#[test]
fn source_blob_corruption_and_repair() {
    case("source_blob_corruption_and_repair", |t| {
        let source = source_tree(t);
        let store = t.create("store");
        t.import(&store, &source);
        for (name, bytes, _) in TREE {
            let original = source.join(name);
            let blob = t.put(&store, &original);
            flip(&object(&store, &blob));
            t.read(&store, &blob).rejected(id(&blob));
            t.verify(&store, "check").rejected(id(&blob));
            assert_eq!(t.put(&store, &original), blob);
            t.verify(&store, "check").accepted();
            assert_eq!(t.read(&store, &blob).accepted().stdout, bytes);
        }
    });
}
