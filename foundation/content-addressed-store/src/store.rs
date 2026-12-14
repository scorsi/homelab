use super::object::{self, Kind, Object, Ref};
use super::{Hasher, hex};
use std::collections::{BTreeMap, BTreeSet};
use std::ffi::CString;
use std::fmt;
use std::fs::{self, File, OpenOptions, Permissions};
use std::io::{self, ErrorKind, Read, Write};
use std::os::fd::AsRawFd;
use std::os::unix::{ffi::OsStrExt, fs::{MetadataExt, OpenOptionsExt, PermissionsExt}};
use std::path::{Path, PathBuf};

const LAYOUT: &[u8] = b"content-addressed-store layout 1\nalgorithm=b3\nencoding=none\n";
const INSTANCE_DIRS: [&str; 6] = ["tmp", "quarantine", "objects", "objects/blob", "objects/tree", "objects/node"];
const HEADER: &[u8] = b"HOBJ\0";
const O_NOFOLLOW: i32 = 0o400000;
const O_DIRECTORY: i32 = 0o200000;
const O_PATH: i32 = 0o10000000;
const AT_FDCWD: i32 = -100;
const RENAME_NOREPLACE: u32 = 1;
const BUF_SIZE: usize = 16 * 1024;

unsafe extern "C" {
    fn renameat2(oldfd: i32, old: *const std::ffi::c_char, newfd: i32, new: *const std::ffi::c_char, flags: u32) -> i32;
    fn getrandom(buf: *mut u8, size: usize, flags: u32) -> isize;
}

#[derive(Debug)]
pub enum Error {
    Io(io::Error),
    Missing(Ref),
    Corrupt(Ref),
    Invalid(&'static str),
    Memory,
    Integrity,
    Temporary,
}

impl From<io::Error> for Error {
    fn from(e: io::Error) -> Self { Self::Io(e) }
}

impl fmt::Display for Error {
    fn fmt(&self, out: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Io(e) => write!(out, "{e}"),
            Self::Missing(r) => write!(out, "missing {r}"),
            Self::Corrupt(r) => write!(out, "corrupt {r}"),
            Self::Invalid(e) => out.write_str(e),
            Self::Memory => out.write_str("store allocation failed"),
            Self::Integrity => out.write_str("store integrity failure"),
            Self::Temporary => out.write_str("temporary leftovers"),
        }
    }
}

type Result<T> = std::result::Result<T, Error>;

pub(super) fn pinned(path: &Path) -> io::Result<File> {
    OpenOptions::new().read(true).custom_flags(O_PATH | O_NOFOLLOW).open(path)
}

pub(super) fn fd_path(file: &File) -> PathBuf {
    PathBuf::from(format!("/proc/self/fd/{}", file.as_raw_fd()))
}

pub(super) fn open_regular(file: &File) -> io::Result<File> { File::open(fd_path(file)) }

pub fn regular(path: &Path) -> io::Result<File> {
    let file = pinned(path)?;
    if !file.metadata()?.is_file() {
        return Err(io::Error::new(ErrorKind::InvalidData, "not a regular file"));
    }
    open_regular(&file)
}

fn directory(path: &Path) -> io::Result<File> {
    OpenOptions::new().read(true).custom_flags(O_DIRECTORY | O_NOFOLLOW).open(path)
}

fn instance_directory(path: &Path) -> io::Result<()> {
    directory(path).map(|_| ()).map_err(|e|
        io::Error::new(e.kind(), format!("store directory {}: {e}", path.display())))
}

fn sync_dir(path: &Path) -> io::Result<()> { publication_io!(Step::DirSync(path.to_owned()), directory(path)?.sync_all()) }

fn parent_of(path: &Path) -> &Path {
    path.parent().filter(|p| !p.as_os_str().is_empty()).unwrap_or(Path::new("."))
}

fn pump(mut input: impl Read, mut consume: impl FnMut(&[u8]) -> Result<()>) -> Result<(u64, super::Digest)> {
    let mut buffer = [0; BUF_SIZE];
    let mut count = 0u64;
    let mut hash = Hasher::new();
    loop {
        let n = match input.read(&mut buffer) {
            Ok(0) => break,
            Ok(n) => n,
            Err(e) if e.kind() == ErrorKind::Interrupted => continue,
            Err(e) => return Err(e.into()),
        };
        count = count.checked_add(n as u64).ok_or(Error::Invalid("object size overflow"))?;
        consume(&buffer[..n])?;
        hash.update(&buffer[..n]);
    }
    Ok((count, hash.finish()))
}

pub fn hash_stream(input: impl Read) -> Result<Ref> {
    let (size, digest) = pump(input, |_| Ok(()))?;
    Ok(Ref { kind: Kind::Blob, size, digest })
}

pub fn hash_file(path: &Path) -> Result<Ref> {
    hash_stream(super::filesystem::regular_without_links(path)?)
}

fn random_name() -> io::Result<String> {
    let mut buf = [0; 16];
    let mut done = 0;
    while done < buf.len() {
        let rest = &mut buf[done..];
        let n = unsafe { getrandom(rest.as_mut_ptr(), rest.len(), 0) };
        if n < 0 {
            let e = io::Error::last_os_error();
            if e.kind() == ErrorKind::Interrupted { continue; }
            return Err(e);
        }
        if n == 0 { return Err(io::Error::new(ErrorKind::UnexpectedEof, "getrandom returned zero")); }
        done += n as usize;
    }
    Ok(hex(&buf))
}

struct Temp {
    path: PathBuf,
    file: File,
    linked: bool,
}

impl Temp {
    fn new(dir: &Path, prefix: &str) -> io::Result<Self> {
        loop {
            let path = dir.join(format!("{prefix}{}", random_name()?));
            match OpenOptions::new().write(true).create_new(true).mode(0o600).open(&path) {
                Ok(file) => return Ok(Self { path, file, linked: true }),
                Err(e) if e.kind() == ErrorKind::AlreadyExists => {}
                Err(e) => return Err(e),
            }
        }
    }
    fn unlink(&mut self) -> io::Result<()> {
        fs::remove_file(&self.path)?;
        self.linked = false;
        Ok(())
    }
}

impl Drop for Temp {
    fn drop(&mut self) {
        if self.linked { let _ = fs::remove_file(&self.path); }
    }
}

pub struct Store {
    root: PathBuf,
    /// Only publication invokes this synchronously, before acknowledging repair.
    pub on_quarantine: Option<fn(Ref)>,
}

struct Location {
    kind: PathBuf,
    shard: PathBuf,
    path: PathBuf,
}

fn inspect(mut file: &File, r: Ref, mut sink: impl Write) -> Result<Option<Object>> {
    if file.metadata()?.len().checked_sub(HEADER.len() as u64) != Some(r.size)
        || r.size > object::max_size(r.kind)
    { return Err(Error::Corrupt(r)); }
    let mut header = [0; HEADER.len()];
    if let Err(e) = file.read_exact(&mut header) {
        return Err(if e.kind() == ErrorKind::UnexpectedEof { Error::Corrupt(r) } else { e.into() });
    }
    if header != HEADER { return Err(Error::Corrupt(r)); }
    let mut structured = Vec::new();
    let (n, digest) = pump(file.take(r.size.saturating_add(1)), |bytes| {
        if r.kind != Kind::Blob {
            structured.try_reserve(bytes.len()).map_err(|_| Error::Memory)?;
            structured.extend_from_slice(bytes);
        }
        sink.write_all(bytes)?;
        Ok(())
    })?;
    if n != r.size || digest != r.digest { return Err(Error::Corrupt(r)); }
    if r.kind == Kind::Blob { return Ok(None); }
    object::decode(r.kind, &structured).map(Some).ok_or(Error::Corrupt(r))
}

fn classify(r: Ref, error: io::Error) -> Error {
    match error.kind() {
        ErrorKind::NotFound => Error::Missing(r),
        ErrorKind::InvalidData => Error::Corrupt(r),
        _ => error.into(),
    }
}

fn invalid_reference_path(error: &Error) -> bool {
    matches!(error, Error::Missing(_) | Error::Corrupt(_))
        || matches!(error, Error::Io(e) if e.kind() == ErrorKind::NotADirectory || e.raw_os_error() == Some(40))
}

impl Store {
    pub fn create(path: &Path, version: u32, algorithm: &str, encoding: &str) -> Result<()> {
        if (version, algorithm, encoding) != (1, "b3", "none") {
            return Err(Error::Invalid("unsupported store configuration"));
        }
        fs::create_dir(path)?;
        for dir in INSTANCE_DIRS {
            fs::create_dir(path.join(dir))?;
        }
        sync_dir(&path.join("objects"))?;
        let mut layout = OpenOptions::new().create_new(true).write(true).open(path.join("layout"))?;
        layout.write_all(LAYOUT)?;
        layout.sync_all()?;
        sync_dir(path)?;
        sync_dir(parent_of(path))?;
        Ok(())
    }

    pub fn open(path: &Path) -> Result<Self> {
        directory(path)?;
        let mut bytes = Vec::new();
        regular(&path.join("layout"))?.take(LAYOUT.len() as u64 + 1).read_to_end(&mut bytes)?;
        if bytes != LAYOUT { return Err(Error::Invalid("unsupported store layout")); }
        for dir in INSTANCE_DIRS { instance_directory(&path.join(dir))?; }
        Ok(Self { root: fs::canonicalize(path)?, on_quarantine: None })
    }

    fn locate(&self, r: Ref, create: bool) -> Result<Location> {
        let kind = self.root.join("objects").join(r.kind.name());
        // Unlike shards, kind directories are mandatory.
        instance_directory(&kind)?;
        let id = r.id();
        let shard = kind.join(&id[3..5]);
        if create {
            match fs::create_dir(&shard) {
                Ok(()) => {}
                Err(e) if e.kind() == ErrorKind::AlreadyExists => {}
                Err(e) => return Err(e.into()),
            }
        }
        directory(&shard).map_err(|e| classify(r, e))?;
        let path = shard.join(id);
        Ok(Location { kind, shard, path })
    }

    fn sync_location(&self, loc: &Location) -> Result<()> {
        // A competing repairer may not yet have synced the preserved inode.
        sync_dir(&self.root.join("quarantine"))?;
        sync_dir(&loc.shard)?;
        sync_dir(&loc.kind)?;
        sync_dir(&self.root.join("objects"))?;
        sync_dir(&self.root)?;
        Ok(())
    }

    fn require(&self, r: Ref, durable: bool) -> Result<()> {
        let loc = self.locate(r, false)?;
        let file = regular(&loc.path).map_err(|e| classify(r, e))?;
        inspect(&file, r, io::sink())?;
        if durable {
            self.sync_location(&loc)?;
            sync_dir(&self.root.join("tmp"))?;
        }
        Ok(())
    }

    pub fn contains(&self, r: Ref) -> Result<bool> {
        match self.require(r, false) {
            Ok(()) => Ok(true),
            Err(Error::Missing(_)) => Ok(false),
            Err(e) => Err(e),
        }
    }

    pub fn put_object(&self, object: &Object) -> Result<Ref> {
        let bytes = object::encode(object).ok_or(Error::Invalid("invalid canonical object"))?;
        self.put_bytes(object.kind(), &bytes)
    }

    pub fn put_bytes(&self, kind: Kind, bytes: &[u8]) -> Result<Ref> {
        let expected = Ref::identify(kind, bytes);
        if kind != Kind::Blob {
            let object = object::decode(kind, bytes).ok_or(Error::Invalid("invalid canonical object"))?;
            for child in object.children() { self.require(child, true)?; }
        }
        self.publish(kind, bytes, Some(expected))
    }

    pub fn put_file(&self, path: &Path) -> Result<Ref> {
        self.put_stream(super::filesystem::regular_without_links(path)?)
    }

    pub fn put_stream(&self, input: impl Read) -> Result<Ref> {
        self.publish(Kind::Blob, input, None)
    }

    fn quarantine(&self, loc: &Location, r: Ref, inode: u64, notify: bool) -> Result<bool> {
        let q = self.root.join("quarantine");
        let dest = q.join(format!("{}-{}-{inode:032x}", r.kind.name(), r.id()));
        let cstr = |p: &Path| CString::new(p.as_os_str().as_bytes()).map_err(|_| Error::Invalid("NUL in store path"));
        let from = cstr(&loc.path)?;
        let to = cstr(&dest)?;
        if unsafe { renameat2(AT_FDCWD, from.as_ptr(), AT_FDCWD, to.as_ptr(), RENAME_NOREPLACE) } != 0 {
            let e = io::Error::last_os_error();
            return match e.kind() {
                ErrorKind::NotFound => Ok(false),
                ErrorKind::AlreadyExists if fs::symlink_metadata(&dest)?.ino() == inode => Ok(false),
                _ => Err(e.into()),
            };
        }
        if notify && let Some(f) = self.on_quarantine { f(r); }
        sync_dir(&q)?;
        sync_dir(&loc.shard)?;
        Ok(true)
    }

    fn publish(&self, kind: Kind, input: impl Read, expected: Option<Ref>) -> Result<Ref> {
        let tmp = self.root.join("tmp");
        let mut stage = Temp::new(&tmp, "")?;
        publication_io!(Step::Write, stage.file.write_all(HEADER))?;
        let (size, digest) = pump(input, |bytes| { publication_io!(Step::Write, stage.file.write_all(bytes))?; Ok(()) })?;
        let r = Ref { kind, size, digest };
        if expected.is_some_and(|want| want != r) { return Err(Error::Corrupt(r)); }
        publication_io!(Step::FileSync, stage.file.sync_all())?;
        let loc = self.locate(r, true)?;
        loop {
            match publication_io!(Step::Link, fs::hard_link(&stage.path, &loc.path)) {
                Ok(()) => break,
                Err(e) if e.kind() == ErrorKind::AlreadyExists => {
                    let file = match regular(&loc.path) {
                        Ok(file) => file,
                        Err(e) if e.kind() == ErrorKind::NotFound => continue,
                        Err(e) => return Err(classify(r, e)),
                    };
                    match inspect(&file, r, io::sink()) {
                        Ok(_) => break,
                        Err(Error::Corrupt(_)) => { self.quarantine(&loc, r, file.metadata()?.ino(), true)?; }
                        Err(e) => return Err(e),
                    }
                }
                Err(e) => return Err(e.into()),
            }
        }
        self.sync_location(&loc)?;
        stage.unlink()?;
        sync_dir(&tmp)?;
        Ok(r)
    }

    /// Bytes delivered to a writer before a failure must be discarded.
    pub fn read_stream(&self, r: Ref, writer: impl Write) -> Result<()> {
        let loc = self.locate(r, false)?;
        let f = regular(&loc.path).map_err(|e| classify(r, e))?;
        inspect(&f, r, writer)?;
        Ok(())
    }

    pub(super) fn structured(&self, r: Ref) -> Result<Object> {
        let loc = self.locate(r, false)?;
        let f = regular(&loc.path).map_err(|e| classify(r, e))?;
        inspect(&f, r, io::sink())?.ok_or(Error::Invalid("expected a structured object"))
    }

    pub fn read(&self, r: Ref) -> Result<Vec<u8>> {
        let mut bytes = Vec::new();
        self.read_stream(r, &mut bytes)?;
        Ok(bytes)
    }

    pub fn materialize_blob(&self, r: Ref, path: &Path, mode: u32) -> Result<()> {
        if r.kind != Kind::Blob { return Err(Error::Invalid("expected a blob")); }
        match fs::symlink_metadata(path) {
            Ok(_) => return Err(io::Error::from(ErrorKind::AlreadyExists).into()),
            Err(e) if e.kind() == ErrorKind::NotFound => {}
            Err(e) => return Err(e.into()),
        }
        let mut stage = Temp::new(parent_of(path), ".cas-")?;
        self.read_stream(r, &mut stage.file)?;
        stage.file.set_permissions(Permissions::from_mode(mode))?;
        fs::hard_link(&stage.path, path)?;
        stage.unlink()?;
        Ok(())
    }

    pub fn closure(&self, root: Ref) -> Result<Vec<Ref>> {
        let mut refs = vec![root];
        let mut sizes = BTreeMap::from([(root.digest, root.size)]);
        let mut seen = BTreeSet::from([root]);
        let mut i = 0;
        while let Some(&r) = refs.get(i) {
            i += 1;
            if r.kind == Kind::Blob { continue; }
            for child in self.structured(r)?.children() {
                let size = sizes.entry(child.digest).or_insert(child.size);
                if *size != child.size { return Err(Error::Invalid("conflicting sizes for an object ID")); }
                if seen.insert(child) { refs.push(child); }
            }
        }
        Ok(refs)
    }

    pub fn verify(&self, repair: bool, mut out: impl Write) -> Result<()> {
        let mut temporary = false;
        let mut bad = false;
        for file in fs::read_dir(self.root.join("tmp"))? {
            temporary = true;
            writeln!(out, "temporary: tmp/{}", file?.file_name().to_string_lossy())?;
        }
        let mut seen = BTreeSet::new();
        for kind_dir in fs::read_dir(self.root.join("objects"))? {
            let kind_dir = kind_dir?;
            let kname = kind_dir.file_name();
            let kind = kname.to_str().and_then(Kind::parse);
            let is_dir = kind_dir.file_type()?.is_dir();
            let Some(kind) = kind.filter(|_| is_dir) else {
                bad = true;
                writeln!(out, "invalid path: objects/{}", kname.to_string_lossy())?;
                continue;
            };
            seen.insert(kind);
            for shard in fs::read_dir(kind_dir.path())? {
                let shard = shard?;
                let shard_name = shard.file_name();
                let raw = shard_name.as_bytes();
                if raw.len() != 2 || !raw.iter().all(|&b| object::hex_byte(b).is_some()) || !shard.file_type()?.is_dir() {
                    bad = true;
                    writeln!(out, "invalid path: {}/{}", kind.name(), shard_name.to_string_lossy())?;
                    continue;
                }
                let mut quarantine = Vec::new();
                for entry in fs::read_dir(shard.path())? {
                    let entry = entry?;
                    let name = entry.file_name();
                    let digest = name.to_str().and_then(object::parse_id);
                    let is_file = entry.file_type()?.is_file();
                    let Some(digest) = digest.filter(|d| hex(&d[..1]).as_bytes() == raw && is_file) else {
                        bad = true;
                        writeln!(out, "invalid path: {}", entry.path().display())?;
                        continue;
                    };
                    let file = match regular(&entry.path()) {
                        Ok(f) => f,
                        Err(e) if e.kind() == ErrorKind::NotFound => continue, // Concurrent quarantine.
                        Err(e) => return Err(e.into()),
                    };
                    let stat = file.metadata()?;
                    let r = Ref { kind, size: stat.len().saturating_sub(HEADER.len() as u64), digest };
                    match inspect(&file, r, io::sink()) {
                        Ok(Some(object)) => for child in object.children() {
                            match self.require(child, false) {
                                Ok(()) => {}
                                Err(e) if invalid_reference_path(&e) => {
                                    bad = true;
                                    writeln!(out, "{e} (referenced by {r})")?;
                                }
                                Err(e) => return Err(e),
                            }
                        },
                        Ok(None) => {}
                        Err(e @ Error::Corrupt(_)) => {
                            bad = true;
                            writeln!(out, "{e}")?;
                            if repair { quarantine.push((r, stat.ino(), entry.path())); }
                        }
                        Err(e) => return Err(e),
                    }
                }
                for (r, inode, path) in quarantine {
                    let loc = Location { kind: kind_dir.path(), shard: shard.path(), path };
                    if self.quarantine(&loc, r, inode, false)? { writeln!(out, "quarantined: {r}")?; }
                }
            }
        }
        for kind in Kind::ALL {
            if !seen.contains(&kind) {
                bad = true;
                writeln!(out, "missing directory: objects/{}", kind.name())?;
            }
        }
        if bad { Err(Error::Integrity) } else if temporary { Err(Error::Temporary) } else { Ok(()) }
    }
}

// In a release build this expands to the original I/O expression, with
// no probe arguments, thread-local state or error-handling changes.
#[cfg(not(test))]
macro_rules! publication_io {
    ($step:expr, $call:expr) => { $call };
}

#[cfg(test)]
macro_rules! publication_io {
    ($step:expr, $call:expr) => { publication_fault::before_io(|| $step).and_then(|()| $call) };
}

use publication_io;

#[cfg(test)]
use publication_fault::Step;

#[cfg(test)]
pub(super) mod publication_fault {
    use std::{cell::RefCell, io, path::PathBuf};

    #[derive(Clone, Debug, PartialEq, Eq)]
    pub(crate) enum Step { Write, FileSync, Link, DirSync(PathBuf) }

    pub(crate) const MESSAGE: &str = "injected publication I/O failure";

    struct Probe {
        fail_at: Option<usize>,
        steps: Vec<Step>,
    }

    thread_local! {
        static PROBE: RefCell<Option<Probe>> = const { RefCell::new(None) };
    }

    // Choose a zero-based call index in the trace of an uninterrupted run.
    // Record the failed operation too; no subsequent call is faulted.
    pub(crate) fn trace<T>(fail_at: Option<usize>, publish: impl FnOnce() -> T) -> (T, Vec<Step>) {
        assert!(PROBE.replace(Some(Probe { fail_at, steps: Vec::new() })).is_none());
        let result = publish();
        (result, PROBE.replace(None).unwrap().steps)
    }

    pub(super) fn before_io(step: impl FnOnce() -> Step) -> io::Result<()> {
        PROBE.with_borrow_mut(|probe| {
            let Some(probe) = probe else { return Ok(()); };
            let fail = probe.fail_at == Some(probe.steps.len());
            probe.steps.push(step());
            if fail { Err(io::Error::other(MESSAGE)) } else { Ok(()) }
        })
    }
}
