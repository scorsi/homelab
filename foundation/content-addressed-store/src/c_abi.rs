//! Adapter for include/hlab-cas.h. Only the store releases the handles it returns.
#![deny(unsafe_op_in_unsafe_fn)]
use crate::digest::{Digest, hash};
use crate::{Error, Kind, Ref, Store, hash_file};
use std::alloc::{Layout, alloc};
use std::borrow::Cow;
use std::ffi::OsStr;
use std::fmt::{self, Write};
use std::io::ErrorKind;
use std::os::unix::ffi::OsStrExt;
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::path::Path;
use std::{ptr, slice};

type RefBytes = [u8; 42];

#[derive(Clone, Copy)]
#[repr(i32)]
enum Code { Invalid = 1, Io, Corrupt, Exists, Memory }

pub struct ErrorObject {
    code: Code,
    text: Cow<'static, [u8]>,
}

static MEMORY: ErrorObject = ErrorObject { code: Code::Memory, text: Cow::Borrowed(b"store allocation failed") };
static PANIC: ErrorObject = ErrorObject { code: Code::Io, text: Cow::Borrowed(b"internal store panic") };

enum Failure {
    Argument,
    UnsupportedConfiguration(&'static str),
    Operation(Error),
}

impl From<Error> for Failure {
    fn from(e: Error) -> Self { Self::Operation(e) }
}

impl Failure {
    fn code(&self) -> Code {
        match self {
            Self::Argument | Self::UnsupportedConfiguration(_) => Code::Invalid,
            Self::Operation(Error::Corrupt(_)) => Code::Corrupt,
            Self::Operation(Error::Memory) => Code::Memory,
            Self::Operation(Error::Io(e)) if e.kind() == ErrorKind::AlreadyExists => Code::Exists,
            Self::Operation(Error::Io(e)) if e.kind() == ErrorKind::OutOfMemory => Code::Memory,
            Self::Operation(_) => Code::Io,
        }
    }
}

type Result<T> = std::result::Result<T, Failure>;

// Stable std has no fallible Box::new. Use the same layout and global allocator
// as Box, so all heap handles can be released with Box::from_raw.
fn boxed<T>(value: T) -> Option<Box<T>> {
    let layout = Layout::new::<T>();
    if layout.size() == 0 { return Some(Box::new(value)); }
    let memory = unsafe { alloc(layout) }.cast::<T>();
    if memory.is_null() { return None; }
    unsafe {
        memory.write(value);
        Some(Box::from_raw(memory))
    }
}

struct Message(Vec<u8>);

impl fmt::Write for Message {
    fn write_str(&mut self, text: &str) -> fmt::Result {
        self.0.try_reserve(text.len()).map_err(|_| fmt::Error)?;
        self.0.extend_from_slice(text.as_bytes());
        Ok(())
    }
}

fn describe(failure: Failure, context: &str) -> *mut ErrorObject {
    let code = failure.code();
    if matches!(code, Code::Memory) { return ptr::from_ref(&MEMORY).cast_mut(); }
    let mut message = Message(Vec::new());
    let written = match failure {
        Failure::Argument => write!(message, "{context}: invalid argument"),
        Failure::UnsupportedConfiguration(text) => write!(message, "{context}: {text}"),
        Failure::Operation(e) => write!(message, "{context}: {e}"),
    };
    if written.is_ok()
        && let Some(error) = boxed(ErrorObject { code, text: Cow::Owned(message.0) })
    {
        return Box::into_raw(error);
    }
    ptr::from_ref(&MEMORY).cast_mut()
}

// Include diagnostics in the unwind guard. On success leave the user's error
// slot untouched. The only other write here publishes an owned error handle.
unsafe fn call(error: *mut *mut ErrorObject, context: &str, operation: impl FnOnce() -> Result<()>) -> i32 {
    let outcome = catch_unwind(AssertUnwindSafe(|| match operation() {
        Ok(()) => (0, ptr::null_mut()),
        Err(e) if error.is_null() => (e.code() as i32, ptr::null_mut()),
        Err(e) => {
            let handle = describe(e, context);
            (unsafe { (*handle).code } as i32, handle)
        }
    }));
    let (code, handle) = outcome.unwrap_or_else(|_| (Code::Io as i32, ptr::from_ref(&PANIC).cast_mut()));
    if !error.is_null() && code != 0 { unsafe { error.write(handle) }; }
    code
}

fn output<T>(p: *mut T) -> Result<()> {
    if p.is_null() { Err(Failure::Argument) } else { Ok(()) }
}

// The C caller owns the buffers and must supply readable/writable memory as
// appropriate. These checks cover logical range errors, not pointer validity.
unsafe fn bytes<'a>(p: *const u8, n: usize) -> Result<&'a [u8]> {
    if n == 0 { return Ok(&[]); }
    if p.is_null() || n > isize::MAX as usize || p.addr().checked_add(n).is_none() {
        return Err(Failure::Argument);
    }
    Ok(unsafe { slice::from_raw_parts(p, n) })
}

unsafe fn path<'a>(p: *const u8, n: usize) -> Result<&'a Path> {
    let b = unsafe { bytes(p, n)? };
    if b.first() != Some(&b'/') || b.contains(&0) { return Err(Failure::Argument); }
    Ok(Path::new(OsStr::from_bytes(b)))
}

unsafe fn reference(p: *const RefBytes) -> Result<Ref> {
    let bytes = unsafe { p.as_ref() }.ok_or(Failure::Argument)?;
    Ref::decode(bytes).ok_or(Failure::Argument)
}

#[unsafe(no_mangle)]
pub extern "C" fn hlab_cas_abi_version() -> u32 { 3 }

#[unsafe(no_mangle)]
pub unsafe extern "C" fn hlab_cas_error_code(error: *const ErrorObject) -> i32 {
    unsafe { error.as_ref() }.map_or(Code::Invalid, |e| e.code) as i32
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn hlab_cas_error_message(error: *const ErrorObject, message: *mut *const u8, len: *mut usize) {
    let text = unsafe { error.as_ref() }.map_or(b"".as_slice(), |e| e.text.as_ref());
    if !message.is_null() { unsafe { message.write(text.as_ptr()) }; }
    if !len.is_null() { unsafe { len.write(text.len()) }; }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn hlab_cas_error_free(error: *mut ErrorObject) {
    if !error.is_null() && !ptr::eq(error, &MEMORY) && !ptr::eq(error, &PANIC) {
        drop(unsafe { Box::from_raw(error) });
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn hlab_cas_blake3(
    data: *const u8, len: usize, digest: *mut Digest, error: *mut *mut ErrorObject,
) -> i32 {
    unsafe { buffer_hash(data, len, digest, error, hash) }
}

unsafe fn buffer_hash(
    data: *const u8, len: usize, digest: *mut Digest, error: *mut *mut ErrorObject,
    compute: impl FnOnce(&[u8]) -> Digest,
) -> i32 {
    unsafe { call(error, "BLAKE3 buffer hash", || {
        output(digest)?;
        let result = compute(bytes(data, len)?);
        digest.write(result);
        Ok(())
    }) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn hlab_cas_hash_file(
    p: *const u8, n: usize, out: *mut RefBytes, error: *mut *mut ErrorObject,
) -> i32 {
    unsafe { call(error, "hash file", || {
        output(out)?;
        let r = hash_file(path(p, n)?)?;
        out.write(r.encode());
        Ok(())
    }) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn hlab_cas_store_create(
    p: *const u8, n: usize, layout_version: u32,
    algorithm: *const u8, algorithm_len: usize, encoding: *const u8, encoding_len: usize,
    error: *mut *mut ErrorObject,
) -> i32 {
    unsafe { call(error, "create store", || {
        let path = path(p, n)?;
        let algorithm = str::from_utf8(bytes(algorithm, algorithm_len)?).map_err(|_| Failure::Argument)?;
        let encoding = str::from_utf8(bytes(encoding, encoding_len)?).map_err(|_| Failure::Argument)?;
        Store::create(path, layout_version, algorithm, encoding).map_err(|e| match e {
            Error::Invalid(text) => Failure::UnsupportedConfiguration(text),
            e => e.into(),
        })
    }) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn hlab_cas_store_open(
    p: *const u8, n: usize, out: *mut *mut Store, error: *mut *mut ErrorObject,
) -> i32 {
    unsafe { call(error, "open store", || {
        output(out)?;
        let store = boxed(Store::open(path(p, n)?)?).ok_or(Error::Memory)?;
        out.write(Box::into_raw(store));
        Ok(())
    }) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn hlab_cas_store_close(store: *mut Store) {
    if !store.is_null() { drop(unsafe { Box::from_raw(store) }); }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn hlab_cas_put_file(
    store: *mut Store, p: *const u8, n: usize, out: *mut RefBytes, error: *mut *mut ErrorObject,
) -> i32 {
    unsafe { call(error, "put file", || {
        let store = store.as_ref().ok_or(Failure::Argument)?;
        output(out)?;
        let r = store.put_file(path(p, n)?)?;
        out.write(r.encode());
        Ok(())
    }) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn hlab_cas_contains(
    store: *mut Store, r: *const RefBytes, present: *mut u8, error: *mut *mut ErrorObject,
) -> i32 {
    unsafe { call(error, "contains", || {
        let store = store.as_ref().ok_or(Failure::Argument)?;
        output(present)?;
        present.write(u8::from(store.contains(reference(r)?)?));
        Ok(())
    }) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn hlab_cas_materialize_blob(
    store: *mut Store, r: *const RefBytes, dest: *const u8, dest_len: usize,
    executable: u8, error: *mut *mut ErrorObject,
) -> i32 {
    unsafe { call(error, "materialize blob", || {
        let store = store.as_ref().ok_or(Failure::Argument)?;
        let r = reference(r)?;
        if r.kind != Kind::Blob || executable > 1 { return Err(Failure::Argument); }
        let mode = if executable == 1 { 0o755 } else { 0o644 };
        Ok(store.materialize_blob(r, path(dest, dest_len)?, mode)?)
    }) }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn catches_an_unexpected_panic_at_the_boundary() {
        let mut error = ptr::null_mut();
        let status = unsafe { call(&mut error, "test", || panic!("test the unwind guard")) };
        assert_eq!(status, Code::Io as i32);
        assert!(ptr::eq(error, &PANIC));
        unsafe { hlab_cas_error_free(error) };
    }

    #[test]
    fn buffer_hash_panic_does_not_write_a_digest() {
        let mut digest = [0xa5; 32];
        let mut error = ptr::null_mut();
        let status = unsafe {
            buffer_hash(ptr::null(), 0, &mut digest, &mut error, |_| panic!("injected hash panic"))
        };
        assert_eq!(status, Code::Io as i32);
        assert!(ptr::eq(error, &PANIC));
        assert_eq!(digest, [0xa5; 32]);
        unsafe { hlab_cas_error_free(error) };
    }
}
