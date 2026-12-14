use super::Scratch;
use crate::{Error, Store};
use std::{ffi::{CString, OsStr, c_char}, fs, io::{self, Write}, os::unix::{
    ffi::OsStrExt, fs::{FileTypeExt, MetadataExt, symlink}, net::UnixListener,
}};
use std::path::PathBuf;
use std::time::{Duration, UNIX_EPOCH};

unsafe extern "C" {
    fn mkfifo(path: *const c_char, mode: u32) -> i32;
    fn setxattr(path: *const c_char, name: *const c_char, value: *const u8, size: usize, flags: i32) -> i32;
}

fn fixture() -> (Scratch, Store, PathBuf) {
    let scratch = Scratch::new();
    let root = scratch.0.join("store");
    Store::create(&root, 1, "b3", "none").unwrap();
    let store = Store::open(&root).unwrap();
    let source = scratch.0.join("source");
    fs::create_dir(&source).unwrap();
    (scratch, store, source)
}

#[test]
fn import_rejects_special_files_and_names_their_paths() {
    let (_scratch, store, source) = fixture();
    let nested = source.join("nested");
    fs::create_dir(&nested).unwrap();
    for (name, is_fifo) in [("pipe", true), ("socket", false)] {
        let path = nested.join(name);
        let _listener = if is_fifo {
            let c_path = CString::new(path.as_os_str().as_bytes()).unwrap();
            // The NUL-terminated path stays live for the duration of the call.
            assert_eq!(unsafe { mkfifo(c_path.as_ptr(), 0o600) }, 0, "{}", io::Error::last_os_error());
            assert!(fs::symlink_metadata(&path).unwrap().file_type().is_fifo());
            None
        } else {
            let listener = UnixListener::bind(&path).unwrap();
            assert!(fs::symlink_metadata(&path).unwrap().file_type().is_socket());
            Some(listener)
        };
        let diagnostic = store.import(&source).unwrap_err().to_string();
        assert!(diagnostic.contains("special files cannot be imported"), "{diagnostic}");
        assert!(diagnostic.contains(path.to_str().unwrap()), "missing {} in {diagnostic}", path.display());
        fs::remove_file(path).unwrap();
    }
}

#[test]
fn import_and_materialize_preserve_raw_byte_names() {
    let (scratch, store, source) = fixture();
    // Both high-byte names would display as two replacement characters if
    // decoded lossily. Create them in reverse bytewise order.
    let names = [b"z".as_slice(), b"\xff\xfe", b"\xff\xff"];
    for name in names.into_iter().rev() {
        symlink("../", source.join(OsStr::from_bytes(name))).unwrap();
    }
    let tree = store.import(&source).unwrap();
    let expected = b"HCAS\x02\x01\x03\0\0\0\x01z\x03\x03\0../\x02\xff\xfe\x03\x03\0../\x02\xff\xff\x03\x03\0../";
    assert_eq!(store.read(tree).unwrap(), expected);
    let dest = scratch.0.join("restored");
    store.materialize(tree, &dest, true).unwrap();
    assert_eq!(fs::read_dir(&dest).unwrap().count(), names.len());
    for name in names {
        let link = dest.join(OsStr::from_bytes(name));
        assert_eq!(fs::read_link(link).unwrap().as_os_str().as_bytes(), b"../");
    }
}

#[test]
fn import_ignores_hard_links_and_materializes_independent_files() {
    let (scratch, store, source) = fixture();
    let copies = scratch.0.join("copies");
    fs::create_dir(&copies).unwrap();
    let contents = b"same file bytes";
    fs::write(source.join("a"), contents).unwrap();
    fs::hard_link(source.join("a"), source.join("b")).unwrap();
    fs::write(copies.join("a"), contents).unwrap();
    fs::write(copies.join("b"), contents).unwrap();
    let status = |dir: &std::path::Path, name| {
        let m = fs::metadata(dir.join(name)).unwrap();
        ((m.dev(), m.ino()), m.nlink())
    };
    assert_eq!(status(&source, "a"), status(&source, "b"));
    assert_eq!(status(&source, "a").1, 2);
    assert_ne!(status(&copies, "a").0, status(&copies, "b").0);

    let linked = store.import(&source).unwrap();
    assert_eq!(store.import(&copies).unwrap(), linked);
    let dest = scratch.0.join("restored");
    store.materialize(linked, &dest, true).unwrap();
    assert_ne!(status(&dest, "a").0, status(&dest, "b").0);
    for name in ["a", "b"] {
        assert_eq!(status(&dest, name).1, 1);
        assert_eq!(fs::read(dest.join(name)).unwrap(), contents);
    }
    fs::write(dest.join("a"), b"changed").unwrap();
    assert_eq!(fs::read(dest.join("b")).unwrap(), contents);
}

#[test]
fn import_ignores_file_atime_and_mtime() {
    let (_scratch, store, source) = fixture();
    let path = source.join("file");
    fs::write(&path, b"unchanged").unwrap();
    let file = fs::File::open(&path).unwrap();
    let (early, late) = (
        UNIX_EPOCH + Duration::from_secs(123_456_789),
        UNIX_EPOCH + Duration::from_secs(987_654_321),
    );
    let import = |atime, mtime| {
        file.set_times(fs::FileTimes::new().set_accessed(atime).set_modified(mtime)).unwrap();
        let stat = file.metadata().unwrap();
        assert_eq!(stat.accessed().unwrap(), atime);
        assert_eq!(stat.modified().unwrap(), mtime);
        store.import(&source).unwrap()
    };
    let baseline = import(early, early);
    assert_eq!(import(late, early), baseline, "atime only");
    assert_eq!(import(early, late), baseline, "mtime only");
}

#[test]
fn import_ignores_user_xattrs() {
    let (_scratch, store, source) = fixture();
    let file = source.join("file");
    fs::write(&file, b"unchanged").unwrap();
    let baseline = store.import(&source).unwrap();
    let c_path = CString::new(file.as_os_str().as_bytes()).unwrap();
    let value = b"metadata, not content";
    const XATTR_CREATE: i32 = 1;
    // The path, name and value all stay live for the duration of the call.
    if unsafe { setxattr(c_path.as_ptr(), c"user.test".as_ptr(), value.as_ptr(), value.len(), XATTR_CREATE) } != 0 {
        let error = io::Error::last_os_error();
        if error.kind() == io::ErrorKind::Unsupported {
            // Write directly to stderr so the check reports an optional skip
            // even when the Rust test harness captures successful test output.
            let _ = writeln!(io::stderr().lock(), "SKIP user.test xattr: {error}");
            return;
        }
        panic!("cannot add user.test xattr: {error}");
    }
    assert_eq!(store.import(&source).unwrap(), baseline);
    println!("PASS import_ignores_user_xattrs (user.test set)");
}

#[test]
fn import_id_tracks_symlink_target_bytes_without_following_them() {
    let (_scratch, store, source) = fixture();
    let link = source.join("link");
    symlink("missing", &link).unwrap();
    let first = store.import(&source).unwrap();
    fs::remove_file(&link).unwrap();
    // These are both dangling and resolve to the same absent path.
    symlink("./missing", &link).unwrap();
    let second = store.import(&source).unwrap();
    assert_ne!(first.id(), second.id());
    assert_eq!(store.read(first).unwrap(), b"HCAS\x02\x01\x01\0\0\0\x04link\x03\x07\0missing");
    assert_eq!(store.read(second).unwrap(), b"HCAS\x02\x01\x01\0\0\0\x04link\x03\x09\0./missing");
}

#[test]
fn import_and_materialize_respect_symlink_target_boundary() {
    const ENAMETOOLONG: i32 = 36;
    let (scratch, store, source) = fixture();
    let link = source.join("link");
    let target = [b'x'; 4095];
    match symlink(OsStr::from_bytes(&target), &link) {
        Ok(()) => {
            let tree = store.import(&source).unwrap();
            let dest = scratch.0.join("restored");
            store.materialize(tree, &dest, true).unwrap();
            assert_eq!(fs::read_link(dest.join("link")).unwrap().as_os_str().as_bytes(), target);
            fs::remove_file(&link).unwrap();
            println!("PASS imported and materialized a 4095-byte symlink target");
        }
        Err(e) if e.raw_os_error() == Some(ENAMETOOLONG) => {
            let _ = writeln!(io::stderr().lock(), "SKIP 4095-byte symlink target: {e}");
        }
        Err(e) => panic!("cannot create 4095-byte symlink: {e}"),
    }
    match symlink(OsStr::from_bytes(&[b'x'; 4096]), &link) {
        Ok(()) => assert!(matches!(store.import(&source), Err(Error::Invalid("invalid symlink target")))),
        Err(e) if e.raw_os_error() == Some(ENAMETOOLONG) => {
            println!("Linux rejected the 4096-byte symlink target before import: {e}");
        }
        Err(e) => panic!("unexpected failure creating 4096-byte symlink: {e}"),
    }
}
