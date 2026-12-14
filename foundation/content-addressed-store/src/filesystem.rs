use super::object::{self, Entry, EntryValue, Object};
use super::store::{fd_path, open_regular, pinned};
use super::{Error, Ref, Store};
use std::ffi::{CString, OsStr, OsString, c_long};
use std::fs::{self, DirBuilder, File, Permissions};
use std::io;
use std::mem::size_of;
use std::os::fd::{AsRawFd, FromRawFd};
use std::os::unix::{ffi::{OsStrExt, OsStringExt}, fs::{DirBuilderExt, PermissionsExt, symlink}};
use std::path::{Component, Path, PathBuf};

unsafe extern "C" {
    fn readlinkat(fd: i32, path: *const std::ffi::c_char, buf: *mut u8, size: usize) -> isize;
    fn syscall(number: c_long, ...) -> c_long;
}

// Linux x86_64 openat2(2) UAPI. All fields are fixed-width, including on the ABI.
const SYS_OPENAT2: c_long = 437;
const AT_FDCWD: c_long = -100;
const O_PATH: u64 = 0o10_000_000;
const O_NOFOLLOW: u64 = 0o400_000;
const O_CLOEXEC: u64 = 0o2_000_000;
const RESOLVE_NO_SYMLINKS: u64 = 0x04;
const ENOSYS: i32 = 38;
const ELOOP: i32 = 40;
const PATH_MAX: usize = 4096; // Includes the terminating NUL.

#[repr(C)]
struct OpenHow {
    flags: u64,
    mode: u64,
    resolve: u64,
}

#[cfg(test)]
thread_local! {
    static OPENAT2_ERROR: std::cell::Cell<Option<i32>> = const { std::cell::Cell::new(None) };
}

fn pin_input(path: &[u8]) -> io::Result<File> {
    #[cfg(test)]
    if let Some(errno) = OPENAT2_ERROR.get() {
        return Err(io::Error::from_raw_os_error(errno));
    }

    let path = CString::new(path).map_err(|e| io::Error::new(io::ErrorKind::InvalidInput, e))?;
    // O_PATH | O_NOFOLLOW allows a final link to be pinned, never followed.
    // The regular-file check rejects it before opening it for reading.
    let how = OpenHow { flags: O_PATH | O_NOFOLLOW | O_CLOEXEC, mode: 0, resolve: RESOLVE_NO_SYMLINKS };
    let fd = unsafe {
        syscall(SYS_OPENAT2, AT_FDCWD, path.as_ptr(), &how as *const OpenHow, size_of::<OpenHow>())
    };
    if fd < 0 { Err(io::Error::last_os_error()) } else { Ok(unsafe { File::from_raw_fd(fd as i32) }) }
}

fn pin_dir(path: &Path) -> Result<File, Error> {
    let f = pinned(path)?;
    if !f.metadata()?.is_dir() { return Err(Error::Invalid("not a directory")); }
    Ok(f)
}

// Hold each opened ancestor until its child is pinned; never follow a
// caller-supplied symlink, including in ancestors of the source or destination.
fn resolve_parent(path: &Path) -> Result<(File, &OsStr), Error> {
    if path.as_os_str().is_empty() { return Err(Error::Invalid("empty path")); }
    let mut dir = pin_dir(Path::new(if path.is_absolute() { "/" } else { "." }))?;
    let mut parts = path.components().filter(|x| *x != Component::RootDir).peekable();
    while let Some(part) = parts.next() {
        let name = part.as_os_str();
        if parts.peek().is_none() { return Ok((dir, name)); }
        dir = pin_dir(&fd_path(&dir).join(name))?;
    }
    Ok((dir, OsStr::new(".")))
}

fn pin_input_walk(path: &Path) -> Result<File, Error> {
    let (parent, name) = resolve_parent(path)?;
    Ok(pinned(&fd_path(&parent).join(name))?)
}

fn input_bytes(path: &Path) -> &[u8] {
    // Path::components in the compatibility walk ignores trailing '/' and
    // '/.'. Do the same here without normalizing away any '..' components.
    let mut bytes = path.as_os_str().as_bytes();
    while bytes.len() > 1 {
        if let Some(prefix) = bytes.strip_suffix(b"/") {
            bytes = prefix;
        } else if let Some(prefix) = bytes.strip_suffix(b"/.") {
            bytes = if prefix.is_empty() { b"/" } else { prefix };
        } else {
            break;
        }
    }
    bytes
}

pub(super) fn regular_without_links(path: &Path) -> Result<File, Error> {
    let bytes = input_bytes(path);
    if bytes.is_empty() { return Err(Error::Invalid("empty path")); }
    let file = if bytes.len() >= PATH_MAX {
        // Linux cannot take this absolute/relative path in one syscall, but
        // the descriptor-relative walk can still resolve it safely.
        pin_input_walk(path)?
    } else {
        match pin_input(bytes) {
            Ok(file) => file,
            // Do not turn permission or resolution failures into a retry.
            Err(e) if e.raw_os_error() == Some(ENOSYS) => pin_input_walk(path)?,
            Err(e) if e.raw_os_error() == Some(ELOOP) || e.kind() == io::ErrorKind::NotADirectory => {
                return Err(Error::Invalid("not a directory"));
            }
            Err(e) => return Err(e.into()),
        }
    };
    if !file.metadata()?.is_file() { return Err(Error::Invalid("not a regular file")); }
    Ok(open_regular(&file)?)
}

fn symlink_target(file: &File) -> Result<Vec<u8>, Error> {
    let mut bytes = vec![0; 4096];
    let n = unsafe { readlinkat(file.as_raw_fd(), c"".as_ptr(), bytes.as_mut_ptr(), bytes.len()) };
    if n < 0 { return Err(io::Error::last_os_error().into()); }
    if n == 0 || n as usize == bytes.len() { return Err(Error::Invalid("invalid symlink target")); }
    bytes.truncate(n as usize);
    Ok(bytes)
}

struct Import {
    dir: File,
    names: std::vec::IntoIter<OsString>,
    entries: Vec<Entry>,
    parent_name: Vec<u8>,
}

impl Import {
    fn start(dir: File, parent_name: Vec<u8>) -> Result<Self, Error> {
        let mut names = Vec::new();
        for entry in fs::read_dir(fd_path(&dir))? {
            let name = entry?.file_name();
            if names.len() == object::MAX_ENTRIES || !object::name_valid(name.as_bytes()) {
                return Err(Error::Invalid("invalid directory entry"));
            }
            names.push(name);
        }
        names.sort_unstable_by(|a, b| a.as_bytes().cmp(b.as_bytes()));
        Ok(Self { dir, names: names.into_iter(), entries: Vec::new(), parent_name })
    }
}

struct Output {
    dir: File,
    entries: std::vec::IntoIter<Entry>,
}

impl Output {
    fn start(store: &Store, path: &Path, r: Ref) -> Result<Self, Error> {
        let Object::Tree(entries) = store.structured(r)? else { return Err(Error::Invalid("expected a tree")); };
        DirBuilder::new().mode(0o700).create(path)?;
        let dir = pin_dir(path)?;
        fs::set_permissions(fd_path(&dir), Permissions::from_mode(0o700))?;
        Ok(Self { dir, entries: entries.into_iter() })
    }
}

impl Store {
    pub fn import(&self, path: &Path) -> Result<Ref, Error> {
        let (parent, name) = resolve_parent(path)?;
        let dir = pin_dir(&fd_path(&parent).join(name))?;
        let mut stack = vec![Import::start(dir, vec![])?];
        loop {
            let frame = stack.last_mut().unwrap();
            if let Some(name) = frame.names.next() {
                let file = pinned(&fd_path(&frame.dir).join(&name))?;
                let stat = file.metadata()?;
                let name = name.into_vec();
                let value = if stat.is_dir() {
                    stack.push(Import::start(file, name)?);
                    continue;
                } else if stat.is_file() {
                    let reference = self.put_stream(open_regular(&file)?)?;
                    EntryValue::File { executable: stat.permissions().mode() & 0o100 != 0, reference }
                } else if stat.file_type().is_symlink() {
                    EntryValue::Symlink(symlink_target(&file)?)
                } else {
                    let mut entry_path = path.to_path_buf();
                    for ancestor in &stack[1..] {
                        entry_path.push(OsStr::from_bytes(&ancestor.parent_name));
                    }
                    entry_path.push(OsStr::from_bytes(&name));
                    return Err(io::Error::new(io::ErrorKind::InvalidData,
                        format!("special files cannot be imported: {entry_path:?}")).into());
                };
                frame.entries.push(Entry { name, value });
            } else {
                let frame = stack.pop().unwrap();
                let reference = self.put_object(&Object::Tree(frame.entries))?;
                if let Some(parent) = stack.last_mut() {
                    parent.entries.push(Entry { name: frame.parent_name, value: EntryValue::Directory(reference) });
                } else {
                    return Ok(reference);
                }
            }
        }
    }

    pub fn materialize(&self, r: Ref, path: &Path, writable: bool) -> Result<(), Error> {
        let (parent, name) = resolve_parent(path)?;
        let mut stack = vec![Output::start(self, &fd_path(&parent).join(name), r)?];
        let write_bit = if writable { 0o200 } else { 0 };
        while let Some(frame) = stack.last_mut() {
            if let Some(entry) = frame.entries.next() {
                let p: PathBuf = fd_path(&frame.dir).join(OsStr::from_bytes(&entry.name));
                match entry.value {
                    EntryValue::Directory(r) => stack.push(Output::start(self, &p, r)?),
                    EntryValue::File { executable, reference } => {
                        self.materialize_blob(reference, &p, (if executable { 0o555 } else { 0o444 }) | write_bit)?;
                    }
                    EntryValue::Symlink(target) => symlink(OsStr::from_bytes(&target), &p)?,
                }
            } else {
                fs::set_permissions(fd_path(&frame.dir), Permissions::from_mode(0o555 | write_bit))?;
                stack.pop();
            }
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{Kind, hash_file, tests::Scratch};

    #[test]
    fn hash_and_put_reject_links_with_and_without_openat2() {
        let scratch = Scratch::new();
        let dir = scratch.0.join("dir");
        fs::create_dir(&dir).unwrap();
        let source = dir.join("data");
        fs::write(&source, b"data").unwrap();
        let final_link = dir.join("link");
        symlink("data", &final_link).unwrap();
        let ancestor_link = scratch.0.join("alias");
        symlink("dir", &ancestor_link).unwrap();
        let store_path = scratch.0.join("store");
        Store::create(&store_path, 1, "b3", "none").unwrap();
        let store = Store::open(&store_path).unwrap();

        for error in [None, Some(ENOSYS)] {
            OPENAT2_ERROR.set(error);
            assert!(matches!(hash_file(&final_link), Err(Error::Invalid("not a regular file"))));
            assert!(matches!(store.put_file(&final_link), Err(Error::Invalid("not a regular file"))));
            let behind_link = ancestor_link.join("data");
            assert!(matches!(hash_file(&behind_link), Err(Error::Invalid("not a directory"))));
            assert!(matches!(store.put_file(&behind_link), Err(Error::Invalid("not a directory"))));
            assert!(matches!(hash_file(&dir), Err(Error::Invalid("not a regular file"))));
            let expected = Ref::identify(Kind::Blob, b"data");
            assert_eq!(hash_file(&source.join(".")).unwrap(), expected);
            assert_eq!(store.put_file(&source).unwrap(), expected);
        }
        OPENAT2_ERROR.set(Some(1)); // A seccomp-style EPERM is not an ENOSYS.
        assert!(matches!(hash_file(&source), Err(Error::Io(e)) if e.raw_os_error() == Some(1)));
        assert!(matches!(store.put_file(&source), Err(Error::Io(e)) if e.raw_os_error() == Some(1)));
        OPENAT2_ERROR.set(None);
    }

    #[test]
    fn resolves_paths_longer_than_one_linux_syscall_can_accept() {
        let scratch = Scratch::new();
        let mut dir = pin_dir(&scratch.0).unwrap();
        let mut path = scratch.0.clone();
        let component = "a".repeat(240);
        for _ in 0..18 {
            let child = fd_path(&dir).join(&component);
            fs::create_dir(&child).unwrap();
            dir = pin_dir(&child).unwrap();
            path.push(&component);
        }
        fs::write(fd_path(&dir).join("data"), b"data").unwrap();
        path.push("data");
        assert!(path.as_os_str().as_bytes().len() >= PATH_MAX);
        let expected = Ref::identify(Kind::Blob, b"data");
        assert_eq!(hash_file(&path).unwrap(), expected);
        let store = scratch.0.join("store");
        Store::create(&store, 1, "b3", "none").unwrap();
        assert_eq!(Store::open(&store).unwrap().put_file(&path).unwrap(), expected);
    }
}
