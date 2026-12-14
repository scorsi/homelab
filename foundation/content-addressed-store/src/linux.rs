use super::{Error, hex};
use std::ffi::{CStr, CString, OsStr, c_long};
use std::fs::{File, OpenOptions};
use std::io::{self, ErrorKind};
use std::mem::size_of;
use std::os::fd::{AsRawFd, FromRawFd};
use std::os::unix::{ffi::OsStrExt, fs::OpenOptionsExt};
use std::path::{Component, Path, PathBuf};

const O_NOFOLLOW: i32 = 0o400000;
const O_DIRECTORY: i32 = 0o200000;
const O_PATH: i32 = 0o10000000;
const AT_FDCWD: i32 = -100;
const RENAME_NOREPLACE: u32 = 1;

unsafe extern "C" {
    fn renameat2(oldfd: i32, old: *const std::ffi::c_char, newfd: i32, new: *const std::ffi::c_char, flags: u32) -> i32;
    fn getrandom(buf: *mut u8, size: usize, flags: u32) -> isize;
    fn readlinkat(fd: i32, path: *const std::ffi::c_char, buf: *mut u8, size: usize) -> isize;
    fn syscall(number: c_long, ...) -> c_long;
}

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

pub(super) fn directory(path: &Path) -> io::Result<File> {
    OpenOptions::new().read(true).custom_flags(O_DIRECTORY | O_NOFOLLOW).open(path)
}

pub(super) fn sync_dir(path: &Path) -> io::Result<()> { directory(path)?.sync_all() }

pub(super) fn rename_noreplace(from: &CStr, to: &CStr) -> io::Result<()> {
    if unsafe { renameat2(AT_FDCWD, from.as_ptr(), AT_FDCWD, to.as_ptr(), RENAME_NOREPLACE) } != 0 {
        return Err(io::Error::last_os_error());
    }
    Ok(())
}

pub(super) fn random_name() -> io::Result<String> {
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

// Linux x86_64 openat2(2) UAPI. All fields are fixed-width, including on the ABI.
const SYS_OPENAT2: c_long = 437;
const O_CLOEXEC: u64 = 0o2_000_000;
const RESOLVE_NO_SYMLINKS: u64 = 0x04;
pub(super) const ENOSYS: i32 = 38;
pub(super) const ELOOP: i32 = 40;
pub(super) const PATH_MAX: usize = 4096; // Includes the terminating NUL.

#[repr(C)]
struct OpenHow {
    flags: u64,
    mode: u64,
    resolve: u64,
}

#[cfg(test)]
thread_local! {
    pub(super) static OPENAT2_ERROR: std::cell::Cell<Option<i32>> = const { std::cell::Cell::new(None) };
}

fn pin_input(path: &[u8]) -> io::Result<File> {
    #[cfg(test)]
    if let Some(errno) = OPENAT2_ERROR.get() {
        return Err(io::Error::from_raw_os_error(errno));
    }

    let path = CString::new(path).map_err(|e| io::Error::new(io::ErrorKind::InvalidInput, e))?;
    // O_PATH | O_NOFOLLOW allows a final link to be pinned, never followed.
    // The regular-file check rejects it before opening it for reading.
    let how = OpenHow { flags: (O_PATH | O_NOFOLLOW) as u64 | O_CLOEXEC, mode: 0, resolve: RESOLVE_NO_SYMLINKS };
    let fd = unsafe {
        syscall(SYS_OPENAT2, AT_FDCWD as c_long, path.as_ptr(), &how as *const OpenHow, size_of::<OpenHow>())
    };
    if fd < 0 { Err(io::Error::last_os_error()) } else { Ok(unsafe { File::from_raw_fd(fd as i32) }) }
}

pub(super) fn pin_dir(path: &Path) -> Result<File, Error> {
    let f = pinned(path)?;
    if !f.metadata()?.is_dir() { return Err(Error::Invalid("not a directory")); }
    Ok(f)
}

// Hold each opened ancestor until its child is pinned; never follow a
// caller-supplied symlink, including in ancestors of the source or destination.
pub(super) fn resolve_parent(path: &Path) -> Result<(File, &OsStr), Error> {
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

pub(super) fn symlink_target(file: &File) -> Result<Vec<u8>, Error> {
    let mut bytes = vec![0; 4096];
    let n = unsafe { readlinkat(file.as_raw_fd(), c"".as_ptr(), bytes.as_mut_ptr(), bytes.len()) };
    if n < 0 { return Err(io::Error::last_os_error().into()); }
    if n == 0 || n as usize == bytes.len() { return Err(Error::Invalid("invalid symlink target")); }
    bytes.truncate(n as usize);
    Ok(bytes)
}
