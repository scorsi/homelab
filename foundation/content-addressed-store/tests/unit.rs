use crate::{Error, Hasher, Kind, Ref, Store, hash, object};
use std::{fs, io::ErrorKind, path::PathBuf};

const VECTORS: &str = include_str!("canonical.tsv");

#[test]
fn published_canonical_vectors() {
    let mut rows = VECTORS.trim_end_matches('\n').lines();
    for kind in [Kind::Blob, Kind::Blob, Kind::Tree, Kind::Node] {
        let line = rows.next().expect("missing canonical vector");
        let [description, encoded, id]: [&str; 3] =
            line.split('\t').collect::<Vec<_>>().try_into().expect("expected three vector fields");
        let bytes: Vec<u8> = if encoded == "-" { vec![] } else {
            assert_eq!(encoded.len() % 2, 0, "odd hex length: {description}");
            encoded.as_bytes().chunks_exact(2)
                .map(|pair| object::hex_byte(pair[0]).unwrap() << 4 | object::hex_byte(pair[1]).unwrap())
                .collect()
        };
        let reference = Ref::identify(kind, &bytes);
        assert_eq!(reference.id(), id, "{description}");
        assert_eq!(Ref::decode(&reference.encode()), Some(reference));
        assert_eq!(Ref::parse(&reference.to_string()), Some(reference));
        let decoded = object::decode(kind, &bytes).unwrap();
        assert_eq!(object::encode(&decoded).unwrap(), bytes);
        if kind != Kind::Blob {
            for n in 0..bytes.len() { assert!(object::decode(kind, &bytes[..n]).is_none()); }
            let mut invalid = bytes;
            invalid.push(0);
            assert!(object::decode(kind, &invalid).is_none());
            invalid.pop();
            invalid[5] = 2;
            assert!(object::decode(kind, &invalid).is_none());
        }
    }
    assert!(rows.next().is_none(), "unexpected extra canonical vector");
}

#[test]
fn streaming_at_block_and_chunk_boundaries() {
    for n in [0, 1, 63, 64, 65, 1023, 1024, 1025, 2048, 2049, 6147] {
        let data: Vec<u8> = (0..n).map(|i| (i % 251) as u8).collect();
        let expected = hash(&data);
        for split in [1, 13, 64, 1023, 1024, 1025] {
            let mut h = Hasher::new();
            for part in data.chunks(split) { h.update(part); h.update(b""); }
            assert_eq!(h.finish(), expected);
        }
    }
}

pub(crate) struct Scratch(pub(crate) PathBuf);

impl Scratch {
    pub(crate) fn new() -> Self {
        // The build action owns its working directory. Use an exclusive local
        // directory so repeated runs, including after an interrupted test, work.
        for n in 0u32.. {
            let path = PathBuf::from(format!(".cas-test-{}-{n}", std::process::id()));
            match fs::create_dir(&path) {
                Ok(()) => return Self(path),
                Err(e) if e.kind() == ErrorKind::AlreadyExists => {}
                Err(e) => panic!("cannot create test directory {}: {e}", path.display()),
            }
        }
        unreachable!()
    }
}

impl Drop for Scratch {
    fn drop(&mut self) { let _ = fs::remove_dir_all(&self.0); }
}

#[test]
fn open_requires_the_layout_file_and_every_mandatory_directory() {
    let scratch = Scratch::new();
    let path = scratch.0.join("store");
    let saved = scratch.0.join("saved");
    Store::create(&path, 1, "b3", "none").unwrap();
    Store::open(&path).unwrap();

    for name in ["objects/blob", "objects/tree", "objects/node", "objects", "tmp", "quarantine", "layout"] {
        let entry = path.join(name);
        fs::rename(&entry, &saved).unwrap();
        assert!(matches!(Store::open(&path), Err(Error::Io(e)) if e.kind() == ErrorKind::NotFound),
            "opening with missing {name} must return an I/O error");
        if name == "layout" {
            fs::create_dir(&entry).unwrap();
        } else {
            fs::write(&entry, b"not a directory").unwrap();
        }
        assert!(matches!(Store::open(&path), Err(Error::Io(_))),
            "opening with a wrong file type for {name} must return an I/O error");
        if name == "layout" { fs::remove_dir(&entry).unwrap(); } else { fs::remove_file(&entry).unwrap(); }
        fs::rename(&saved, &entry).unwrap();
    }
}

#[test]
fn contains_distinguishes_an_absent_blob_from_a_corrupt_one() {
    let scratch = Scratch::new();
    let path = scratch.0.join("store");
    Store::create(&path, 1, "b3", "none").unwrap();
    let store = Store::open(&path).unwrap();
    let payload = b"blob";
    let reference = Ref::identify(Kind::Blob, payload);
    assert!(!store.contains(reference).unwrap());
    assert_eq!(store.put_bytes(Kind::Blob, payload).unwrap(), reference);
    assert!(store.contains(reference).unwrap());

    let id = reference.id();
    let object = path.join("objects/blob").join(&id[3..5]).join(id);
    let mut bytes = fs::read(&object).unwrap();
    *bytes.last_mut().unwrap() ^= 1;
    fs::write(&object, bytes).unwrap();
    assert!(matches!(store.contains(reference), Err(Error::Corrupt(r)) if r == reference));

    fs::remove_file(object).unwrap();
    assert!(!store.contains(reference).unwrap()); // The shard still exists.
}

#[test]
fn contains_rejects_a_kind_directory_lost_after_open() {
    let scratch = Scratch::new();
    let path = scratch.0.join("store");
    Store::create(&path, 1, "b3", "none").unwrap();
    let store = Store::open(&path).unwrap();
    fs::remove_dir(path.join("objects/blob")).unwrap();

    let reference = Ref::identify(Kind::Blob, b"absent");
    assert!(matches!(store.contains(reference), Err(Error::Io(e)) if e.kind() == ErrorKind::NotFound));
}

#[test]
fn typed_publication_requires_dependencies_without_merging_equal_ids() {
    let scratch = Scratch::new();
    let path = scratch.0.join("typed-store");
    Store::create(&path, 1, "b3", "none").unwrap();
    let store = Store::open(&path).unwrap();
    let payload = b"leaf";
    let leaf = Ref::identify(Kind::Blob, payload);
    let object = object::Object::Node { refs: vec![leaf], payload: vec![0xff, 0] };
    assert!(matches!(store.put_object(&object), Err(Error::Missing(r)) if r == leaf));
    assert_eq!(store.put_bytes(Kind::Blob, payload).unwrap(), leaf);
    let parent = store.put_object(&object).unwrap();
    let bytes = object::encode(&object).unwrap();
    let alias = store.put_bytes(Kind::Blob, &bytes).unwrap();
    assert_eq!(parent.digest, alias.digest);
    let top = store.put_object(&object::Object::Node { refs: vec![alias, parent], payload: vec![] }).unwrap();
    assert_eq!(store.closure(top).unwrap(), [top, alias, parent, leaf]);
    assert_eq!(store.read(parent).unwrap(), store.read(alias).unwrap());
    store.verify(false, std::io::sink()).unwrap();

    let id = leaf.id();
    fs::remove_file(path.join("objects/blob").join(&id[3..5]).join(id)).unwrap();
    assert_eq!(store.closure(parent).unwrap(), [parent, leaf]); // Traversal doesn't open blobs.
    assert!(matches!(store.verify(true, std::io::sink()), Err(Error::Integrity)));
    assert_eq!(store.read(parent).unwrap(), bytes); // Verification did not quarantine the parent.
}
