use super::layout::parent_of;
use super::linux::{fd_path, open_regular, pin_dir, pinned, resolve_parent, symlink_target};
use super::object::{self, Entry, EntryValue, Object};
use super::publish::Temp;
use super::{Error, Kind, Ref, Store};
use std::ffi::{OsStr, OsString};
use std::fs::{self, DirBuilder, File, Permissions};
use std::io::{self, ErrorKind};
use std::os::unix::{ffi::{OsStrExt, OsStringExt}, fs::{DirBuilderExt, PermissionsExt, symlink}};
use std::path::{Path, PathBuf};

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
    /// Length of this directory's path below the root of the tree being written.
    at: usize,
}

impl Output {
    fn start(store: &Store, path: &Path, r: Ref, at: usize) -> Result<Self, Error> {
        let Object::Tree(entries) = store.structured(r)? else { return Err(Error::Invalid("expected a tree")); };
        DirBuilder::new().mode(0o700).create(path)?;
        let dir = pin_dir(path)?;
        fs::set_permissions(fd_path(&dir), Permissions::from_mode(0o700))?;
        Ok(Self { dir, entries: entries.into_iter(), at })
    }
}

impl Store {
    pub fn materialize_blob(&self, r: Ref, path: &Path, mode: u32) -> Result<(), Error> {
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
        self.materialize_located(r, path, writable).map_err(|(error, _)| error)
    }

    /// Like `materialize`. A failure also carries the path, relative to the root of the tree,
    /// of the entry that was being written: its names joined by `/`, empty for the root tree.
    pub fn materialize_located(&self, r: Ref, path: &Path, writable: bool) -> Result<(), (Error, Vec<u8>)> {
        let mut at = Vec::new();
        self.write_tree(r, path, writable, &mut at).map_err(|error| (error, at))
    }

    fn write_tree(&self, r: Ref, path: &Path, writable: bool, at: &mut Vec<u8>) -> Result<(), Error> {
        // An existing destination is refused before the instance is read. Ask first as the
        // system resolves the path, so that one reached through a linked ancestor is seen,
        // then below its pinned parent, which also answers for a path too long for one call.
        if fs::symlink_metadata(path).is_ok() { return Err(io::Error::from(ErrorKind::AlreadyExists).into()); }
        let (parent, name) = resolve_parent(path)?;
        let root = fd_path(&parent).join(name);
        match fs::symlink_metadata(&root) {
            Ok(_) => return Err(io::Error::from(ErrorKind::AlreadyExists).into()),
            Err(e) if e.kind() == ErrorKind::NotFound => {}
            Err(e) => return Err(e.into()),
        }
        // Creating the root never adopts an existing file: if one appeared since the check,
        // this fails with the same error and nothing has been written.
        let mut stack = vec![Output::start(self, &root, r, 0)?];
        // Below the root, the destination is this call's own. A name that already exists there
        // collides in the filesystem: it is not the caller's existing destination.
        let own = |result: Result<(), Error>| result.map_err(|error| match error {
            Error::Io(e) if e.kind() == ErrorKind::AlreadyExists =>
                Error::Io(io::Error::other("an entry name already exists in the directory being written")),
            error => error,
        });
        let write_bit = if writable { 0o200 } else { 0 };
        while let Some(frame) = stack.last_mut() {
            at.truncate(frame.at);
            if let Some(entry) = frame.entries.next() {
                if !at.is_empty() { at.push(b'/'); }
                at.extend_from_slice(&entry.name);
                let p: PathBuf = fd_path(&frame.dir).join(OsStr::from_bytes(&entry.name));
                match entry.value {
                    EntryValue::Directory(r) => match Output::start(self, &p, r, at.len()) {
                        Ok(output) => stack.push(output),
                        Err(error) => return own(Err(error)),
                    },
                    EntryValue::File { executable, reference } => {
                        own(self.materialize_blob(reference, &p, (if executable { 0o555 } else { 0o444 }) | write_bit))?;
                    }
                    EntryValue::Symlink(target) => own(symlink(OsStr::from_bytes(&target), &p).map_err(Error::from))?,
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
    use crate::linux::{ENOSYS, OPENAT2_ERROR, PATH_MAX};
    use crate::{hash_file, tests::Scratch};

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
