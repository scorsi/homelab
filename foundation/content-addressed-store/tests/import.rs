use super::Scratch;
use crate::Store;
use std::{ffi::{CString, c_char}, fs, io, os::unix::{
    ffi::OsStrExt, fs::FileTypeExt, net::UnixListener,
}};
use std::path::PathBuf;

unsafe extern "C" {
    fn mkfifo(path: *const c_char, mode: u32) -> i32;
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
