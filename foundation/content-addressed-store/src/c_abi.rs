//! Adapter for include/hlab-cas.h. Only the store releases the handles it returns.
#![deny(unsafe_op_in_unsafe_fn)]
use crate::digest::{Digest, hash};
use crate::object::{self, Entry, EntryValue, Object};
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
enum Code { Invalid = 1, Io, Corrupt, Exists, Memory, Missing }

pub struct ErrorObject {
    code: Code,
    text: Cow<'static, [u8]>,
}

static MEMORY: ErrorObject = ErrorObject { code: Code::Memory, text: Cow::Borrowed(b"store allocation failed") };
static PANIC: ErrorObject = ErrorObject { code: Code::Io, text: Cow::Borrowed(b"internal store panic") };

/// Byte buffer handed to the caller, released only by hlab_cas_bytes_free.
pub struct BytesObject(Vec<u8>);

/// Tree handed to the caller, released only by hlab_cas_tree_free. `entries` is the array that
/// the caller reads: its pointers lead to the heap buffers of the other two fields, which stay in
/// place when this object moves and are never modified.
pub struct TreeObject {
    entries: Vec<TreeEntry>,
    _refs: Vec<RefBytes>,
    _tree: Vec<Entry>,
}

/// The layout of hlab_cas_tree_entry.
#[repr(C)]
pub struct TreeEntry {
    name: *const u8,
    name_len: usize,
    reference: *const RefBytes,
    target: *const u8,
    target_len: usize,
    entry_type: u8,
}

enum Failure {
    Argument,
    UnsupportedConfiguration(&'static str),
    Operation(Error),
    /// A failure of tree materialization at an entry path, relative to the root of the tree.
    Located(Error, Vec<u8>),
}

impl From<Error> for Failure {
    fn from(e: Error) -> Self { Self::Operation(e) }
}

impl Failure {
    fn code(&self) -> Code {
        let error = match self {
            Self::Argument | Self::UnsupportedConfiguration(_) => return Code::Invalid,
            Self::Operation(error) | Self::Located(error, _) => error,
        };
        match error {
            Error::Corrupt(_) | Error::ConflictingSizes(_) => Code::Corrupt,
            Error::Missing(_) => Code::Missing,
            Error::Memory => Code::Memory,
            Error::Io(e) if e.kind() == ErrorKind::AlreadyExists => Code::Exists,
            Error::Io(e) if e.kind() == ErrorKind::OutOfMemory => Code::Memory,
            _ => Code::Io,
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

impl Message {
    // The path that needs an object, as the header specifies it: printable ASCII in quotes.
    fn located(&mut self, context: &str, error: &Error, at: &[u8]) -> fmt::Result {
        write!(self, "{context}: {error} at \"")?;
        if at.is_empty() { self.write_str(".")?; }
        for &byte in at {
            match byte {
                b'"' | b'\\' => write!(self, "\\{}", byte as char)?,
                0x20..=0x7e => self.write_char(byte as char)?,
                _ => write!(self, "\\x{byte:02x}")?,
            }
        }
        self.write_str("\"")
    }
}

fn describe(failure: Failure, context: &str) -> *mut ErrorObject {
    let code = failure.code();
    if matches!(code, Code::Memory) { return ptr::from_ref(&MEMORY).cast_mut(); }
    let mut message = Message(Vec::new());
    let written = match failure {
        Failure::Argument => write!(message, "{context}: invalid argument"),
        Failure::UnsupportedConfiguration(text) => write!(message, "{context}: {text}"),
        Failure::Located(e @ (Error::Missing(_) | Error::Corrupt(_)), at) => message.located(context, &e, &at),
        Failure::Operation(e) | Failure::Located(e, _) => write!(message, "{context}: {e}"),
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

fn copy(source: &[u8]) -> Result<Vec<u8>> {
    let mut bytes = Vec::new();
    bytes.try_reserve_exact(source.len()).map_err(|_| Error::Memory)?;
    bytes.extend_from_slice(source);
    Ok(bytes)
}

fn wire(refs: &[Ref]) -> Result<Vec<u8>> {
    let mut bytes = Vec::new();
    bytes.try_reserve_exact(refs.len() * 42).map_err(|_| Error::Memory)?;
    for r in refs { bytes.extend_from_slice(&r.encode()); }
    Ok(bytes)
}

fn buffer(bytes: Vec<u8>) -> Result<Box<BytesObject>> {
    Ok(boxed(BytesObject(bytes)).ok_or(Error::Memory)?)
}

// Describe a verified tree in the structure of the header, in its stored order.
fn described_tree(tree: Vec<Entry>) -> Result<Box<TreeObject>> {
    let mut refs = Vec::new();
    refs.try_reserve_exact(tree.len()).map_err(|_| Error::Memory)?;
    refs.extend(tree.iter().filter_map(|entry| match entry.value {
        EntryValue::File { reference, .. } | EntryValue::Directory(reference) => Some(reference.encode()),
        EntryValue::Symlink(_) => None,
    }));
    let mut entries = Vec::new();
    entries.try_reserve_exact(tree.len()).map_err(|_| Error::Memory)?;
    // Every entry but a symbolic link takes the next reference.
    let mut stored = refs.iter();
    for entry in &tree {
        let (entry_type, target) = match &entry.value {
            EntryValue::File { executable, .. } => (u8::from(*executable), None),
            EntryValue::Directory(_) => (2, None),
            EntryValue::Symlink(target) => (3, Some(target)),
        };
        entries.push(TreeEntry {
            name: entry.name.as_ptr(),
            name_len: entry.name.len(),
            reference: if target.is_some() { None } else { stored.next() }.map_or(ptr::null(), ptr::from_ref),
            target: target.map_or(ptr::null(), |t| t.as_ptr()),
            target_len: target.map_or(0, Vec::len),
            entry_type,
        });
    }
    Ok(boxed(TreeObject { entries, _refs: refs, _tree: tree }).ok_or(Error::Memory)?)
}

// What one entry describes, borrowed from the caller.
enum Described<'a> {
    File { executable: bool, reference: Ref },
    Directory(Ref),
    Symlink(&'a [u8]),
}

// Everything that can be decided for one entry alone, without copying anything: an
// oversized name or target is refused by its length, before any byte of it is read.
unsafe fn described<'a>(entry: &TreeEntry) -> Result<(&'a [u8], Described<'a>)> {
    let name = unsafe { bytes(entry.name, entry.name_len)? };
    if !object::name_valid(name) { return Err(Failure::Argument); }
    let value = if entry.entry_type == 3 {
        if !entry.reference.is_null() { return Err(Failure::Argument); }
        let target = unsafe { bytes(entry.target, entry.target_len)? };
        if !object::target_valid(target) { return Err(Failure::Argument); }
        Described::Symlink(target)
    } else {
        if entry.entry_type > 3 || !entry.target.is_null() || entry.target_len != 0 {
            return Err(Failure::Argument);
        }
        let reference = unsafe { reference(entry.reference)? };
        match (entry.entry_type, reference.kind) {
            (2, Kind::Tree) => Described::Directory(reference),
            (0 | 1, Kind::Blob) => Described::File { executable: entry.entry_type == 1, reference },
            _ => return Err(Failure::Argument),
        }
    };
    Ok((name, value))
}

unsafe fn tree_entry(entry: &TreeEntry) -> Result<Entry> {
    let (name, value) = unsafe { described(entry)? };
    let value = match value {
        Described::File { executable, reference } => EntryValue::File { executable, reference },
        Described::Directory(reference) => EntryValue::Directory(reference),
        Described::Symlink(target) => EntryValue::Symlink(copy(target)?),
    };
    Ok(Entry { name: copy(name)?, value })
}

// Publish a structured object that came from the caller. An object that the canonical
// format refuses is the caller's argument; anything later is the instance's answer.
fn publish(store: &Store, object: &Object) -> Result<Ref> {
    let canonical = object::encode(object).ok_or(Failure::Argument)?;
    Ok(store.put_bytes(object.kind(), &canonical)?)
}

#[unsafe(no_mangle)]
pub extern "C" fn hlab_cas_abi_version() -> u32 { 5 }

#[unsafe(no_mangle)]
pub unsafe extern "C" fn hlab_cas_error_code(error: *const ErrorObject) -> i32 {
    unsafe { error.as_ref() }.map_or(Code::Invalid, |e| e.code) as i32
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn hlab_cas_error_message(error: *const ErrorObject, message: *mut *const u8, len: *mut usize) {
    // A slice pointer is never null: a NULL error still yields a non-NULL pointer and a length of 0.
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

#[unsafe(no_mangle)]
pub unsafe extern "C" fn hlab_cas_bytes_data(bytes: *const BytesObject, data: *mut *const u8, len: *mut usize) {
    // A slice pointer is never null: NULL bytes still yield a non-NULL pointer and a length of 0.
    let content = unsafe { bytes.as_ref() }.map_or(b"".as_slice(), |b| b.0.as_slice());
    if !data.is_null() { unsafe { data.write(content.as_ptr()) }; }
    if !len.is_null() { unsafe { len.write(content.len()) }; }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn hlab_cas_bytes_free(bytes: *mut BytesObject) {
    if !bytes.is_null() { drop(unsafe { Box::from_raw(bytes) }); }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn hlab_cas_tree_entries(
    tree: *const TreeObject, entries: *mut *const TreeEntry, count: *mut usize,
) {
    // A slice pointer is never null and always aligned: so is the one of a NULL or an empty tree.
    let content = unsafe { tree.as_ref() }.map_or([].as_slice(), |t| t.entries.as_slice());
    if !entries.is_null() { unsafe { entries.write(content.as_ptr()) }; }
    if !count.is_null() { unsafe { count.write(content.len()) }; }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn hlab_cas_tree_free(tree: *mut TreeObject) {
    if !tree.is_null() { drop(unsafe { Box::from_raw(tree) }); }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn hlab_cas_put_tree(
    store: *mut Store, entries: *const TreeEntry, count: usize, out: *mut RefBytes,
    error: *mut *mut ErrorObject,
) -> i32 {
    unsafe { call(error, "put tree", || {
        let store = store.as_ref().ok_or(Failure::Argument)?;
        output(out)?;
        // Refuse the count before reading or reserving anything for it.
        if count > object::MAX_ENTRIES || (count != 0 && (entries.is_null() || !entries.is_aligned())) {
            return Err(Failure::Argument);
        }
        let entries = if count == 0 { &[] } else { slice::from_raw_parts(entries, count) };
        // Refuse every entry that is invalid on its own before reserving or copying anything.
        for entry in entries { described(entry)?; }
        let mut tree = Vec::new();
        tree.try_reserve_exact(count).map_err(|_| Error::Memory)?;
        for entry in entries { tree.push(tree_entry(entry)?); }
        // The encoder requires strictly increasing names: after the sort, only a duplicate fails.
        tree.sort_unstable_by(|a, b| a.name.cmp(&b.name));
        let r = publish(store, &Object::Tree(tree))?;
        out.write(r.encode());
        Ok(())
    }) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn hlab_cas_put_node(
    store: *mut Store, refs: *const u8, count: usize, payload: *const u8, payload_len: usize,
    out: *mut RefBytes, error: *mut *mut ErrorObject,
) -> i32 {
    unsafe { call(error, "put node", || {
        let store = store.as_ref().ok_or(Failure::Argument)?;
        output(out)?;
        // Refuse the sizes before reading or reserving anything for them.
        if count > object::MAX_REFS || payload_len > object::MAX_PAYLOAD { return Err(Failure::Argument); }
        let raw = bytes(refs, count * 42)?;
        let payload = bytes(payload, payload_len)?;
        // Refuse a malformed reference before reserving or copying anything.
        if raw.chunks_exact(42).any(|r| Ref::decode(r).is_none()) { return Err(Failure::Argument); }
        let mut decoded = Vec::new();
        decoded.try_reserve_exact(count).map_err(|_| Error::Memory)?;
        decoded.extend(raw.chunks_exact(42).filter_map(Ref::decode));
        let payload = copy(payload)?;
        let r = publish(store, &Object::Node { refs: decoded, payload })?;
        out.write(r.encode());
        Ok(())
    }) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn hlab_cas_read_node(
    store: *mut Store, r: *const RefBytes, out_refs: *mut *mut BytesObject,
    out_payload: *mut *mut BytesObject, error: *mut *mut ErrorObject,
) -> i32 {
    unsafe { call(error, "read node", || {
        let store = store.as_ref().ok_or(Failure::Argument)?;
        output(out_refs)?;
        output(out_payload)?;
        // One slot cannot hold both buffers: the second would overwrite the first.
        if ptr::eq(out_refs, out_payload) { return Err(Failure::Argument); }
        let r = reference(r)?;
        if r.kind != Kind::Node { return Err(Failure::Argument); }
        let Object::Node { refs, payload } = store.structured(r)? else { return Err(Error::Corrupt(r).into()); };
        // Own both buffers before publishing either: a failure here releases what exists.
        let refs = buffer(wire(&refs)?)?;
        let payload = buffer(payload)?;
        out_refs.write(Box::into_raw(refs));
        out_payload.write(Box::into_raw(payload));
        Ok(())
    }) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn hlab_cas_read_tree(
    store: *mut Store, r: *const RefBytes, out_tree: *mut *mut TreeObject,
    error: *mut *mut ErrorObject,
) -> i32 {
    unsafe { call(error, "read tree", || {
        let store = store.as_ref().ok_or(Failure::Argument)?;
        output(out_tree)?;
        let r = reference(r)?;
        if r.kind != Kind::Tree { return Err(Failure::Argument); }
        // The stored bytes are verified whole before any of them is decoded.
        let Object::Tree(tree) = store.structured(r)? else { return Err(Error::Corrupt(r).into()); };
        out_tree.write(Box::into_raw(described_tree(tree)?));
        Ok(())
    }) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn hlab_cas_closure(
    store: *mut Store, root: *const RefBytes, out_refs: *mut *mut BytesObject,
    error: *mut *mut ErrorObject,
) -> i32 {
    unsafe { call(error, "closure", || {
        let store = store.as_ref().ok_or(Failure::Argument)?;
        output(out_refs)?;
        let refs = buffer(wire(&store.closure(reference(root)?)?)?)?;
        out_refs.write(Box::into_raw(refs));
        Ok(())
    }) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn hlab_cas_materialize_tree(
    store: *mut Store, r: *const RefBytes, dest: *const u8, dest_len: usize,
    writable: u8, error: *mut *mut ErrorObject,
) -> i32 {
    unsafe { call(error, "materialize tree", || {
        let store = store.as_ref().ok_or(Failure::Argument)?;
        let r = reference(r)?;
        if r.kind != Kind::Tree || writable > 1 { return Err(Failure::Argument); }
        store.materialize_located(r, path(dest, dest_len)?, writable == 1)
            .map_err(|(error, at)| Failure::Located(error, at))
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
