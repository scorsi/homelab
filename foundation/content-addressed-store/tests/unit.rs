use crate::{Error, Hasher, Kind, Ref, Store, hash, object};
use crate::store::publication_fault::{self, Step};
use std::{fs, io::ErrorKind, os::unix::fs::{MetadataExt, PermissionsExt}, path::{Path, PathBuf}};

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
fn import_uses_only_the_owner_execute_bit() {
    use object::{Entry, EntryValue, Object};
    let scratch = Scratch::new();
    let root = scratch.0.join("store");
    Store::create(&root, 1, "b3", "none").unwrap();
    let store = Store::open(&root).unwrap();
    let source = scratch.0.join("source");
    fs::create_dir(&source).unwrap();
    let bytes = b"same content";
    let blob = Ref::identify(Kind::Blob, bytes);
    let mut entries = Vec::new();
    for (mode, executable) in [
        (0o100, true), (0o644, false), (0o645, false), (0o654, false), (0o711, true), (0o744, true),
    ] {
        let name = format!("{mode:03o}");
        let file = source.join(&name);
        fs::write(&file, bytes).unwrap();
        fs::set_permissions(&file, fs::Permissions::from_mode(mode)).unwrap();
        entries.push(Entry { name: name.into_bytes(), value: EntryValue::File { executable, reference: blob } });
    }

    let tree = match store.import(&source) {
        Ok(tree) => tree,
        Err(Error::Io(e)) if e.kind() == ErrorKind::PermissionDenied => {
            // Import must read the bytes. Without DAC override, mode 0100
            // denies that read; add only owner-read, preserving all execute bits.
            let file = source.join("100");
            assert_eq!(fs::File::open(&file).unwrap_err().kind(), ErrorKind::PermissionDenied);
            fs::set_permissions(&file, fs::Permissions::from_mode(0o500)).unwrap();
            store.import(&source).unwrap()
        }
        Err(e) => panic!("cannot import files: {e}"),
    };
    assert_eq!(object::decode(Kind::Tree, &store.read(tree).unwrap()), Some(Object::Tree(entries)));
}

#[test]
fn imported_tree_id_tracks_the_owner_execute_bit_only() {
    let scratch = Scratch::new();
    let root = scratch.0.join("store");
    Store::create(&root, 1, "b3", "none").unwrap();
    let store = Store::open(&root).unwrap();
    let source = scratch.0.join("source");
    fs::create_dir(&source).unwrap();
    let file = source.join("file");
    fs::write(&file, b"same content").unwrap();
    let import_id = |mode| {
        fs::set_permissions(&file, fs::Permissions::from_mode(mode)).unwrap();
        store.import(&source).unwrap().id()
    };

    let regular = import_id(0o644);
    assert_eq!(import_id(0o654), regular); // Add group execute.
    assert_eq!(import_id(0o645), regular); // Add other execute.
    assert_eq!(import_id(0o655), regular); // Add both.
    let executable = import_id(0o744);
    assert_ne!(executable, regular); // Add only owner execute.
    assert_eq!(import_id(0o755), executable);
    assert_eq!(import_id(0o644), regular); // Restore the original mode.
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

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Publication { Bytes, Stream, File, Tree, Node, Dedup, Repair }

#[derive(Clone, Copy)]
enum FinalName { Absent, Valid, OriginalCorrupt }

struct PublicationFixture {
    _scratch: Scratch,
    root: PathBuf,
    source: PathBuf,
    scenario: Publication,
    target: Ref,
    bytes: Vec<u8>,
    object: Option<object::Object>,
    children: Vec<Ref>,
    original_inode: Option<u64>,
    corrupt_bytes: Vec<u8>,
}

fn object_path(root: &Path, reference: Ref) -> PathBuf {
    let id = reference.id();
    root.join("objects").join(reference.kind.name()).join(&id[3..5]).join(id)
}

fn entries(path: &Path) -> Vec<PathBuf> {
    let mut paths: Vec<_> = fs::read_dir(path).unwrap().map(|e| e.unwrap().path()).collect();
    paths.sort();
    paths
}

impl PublicationFixture {
    fn new(scenario: Publication) -> Self {
        use object::{Entry, EntryValue, Object};
        let scratch = Scratch::new();
        let root = fs::canonicalize(&scratch.0).unwrap().join("store");
        let source = root.with_file_name("source");
        Store::create(&root, 1, "b3", "none").unwrap();
        let store = Store::open(&root).unwrap();
        let mut children = Vec::new();
        let object = if matches!(scenario, Publication::Tree | Publication::Node) {
            let blob = store.put_bytes(Kind::Blob, b"child").unwrap();
            let subtree = store.put_object(&Object::Tree(vec![])).unwrap();
            children.extend([blob, subtree]);
            Some(if scenario == Publication::Tree {
                Object::Tree(vec![
                    Entry { name: b"file".to_vec(), value: EntryValue::File { executable: false, reference: blob } },
                    Entry { name: b"subtree".to_vec(), value: EntryValue::Directory(subtree) },
                ])
            } else {
                Object::Node { refs: children.clone(), payload: b"node payload".to_vec() }
            })
        } else {
            None
        };
        let (kind, bytes) = match &object {
            Some(o) => (o.kind(), object::encode(o).unwrap()),
            // Three reads with the publication pump's 16 KiB buffer.
            None if matches!(scenario, Publication::Stream | Publication::File) => (Kind::Blob, vec![0x6a; 32 * 1024 + 1]),
            None => (Kind::Blob, b"publication payload".to_vec()),
        };
        if scenario == Publication::File { fs::write(&source, &bytes).unwrap(); }
        let target = Ref::identify(kind, &bytes);
        let mut original_inode = None;
        let mut corrupt_bytes = Vec::new();
        if matches!(scenario, Publication::Dedup | Publication::Repair) {
            assert_eq!(store.put_bytes(Kind::Blob, &bytes).unwrap(), target);
            let final_path = object_path(&root, target);
            original_inode = Some(fs::metadata(&final_path).unwrap().ino());
            if scenario == Publication::Repair {
                corrupt_bytes = fs::read(&final_path).unwrap();
                *corrupt_bytes.last_mut().unwrap() ^= 1;
                fs::write(final_path, &corrupt_bytes).unwrap();
            }
        }
        Self { _scratch: scratch, root, source, scenario, target, bytes, object, children, original_inode, corrupt_bytes }
    }

    fn publish(&self, store: &Store) -> Result<Ref, Error> {
        match self.scenario {
            Publication::Stream => store.put_stream(self.bytes.as_slice()),
            Publication::File => store.put_file(&self.source),
            Publication::Tree | Publication::Node => store.put_object(self.object.as_ref().unwrap()),
            _ => store.put_bytes(Kind::Blob, &self.bytes),
        }
    }

    fn expected_steps(&self) -> Vec<Step> {
        // Document the coverage independently of what the successful probe sees.
        // Check the directory paths as well as positions: several sequences sync
        // the same directories for different objects or at different phases.
        let location_syncs = |reference| {
            let path = object_path(&self.root, reference);
            let shard = path.parent().unwrap();
            [
                self.root.join("quarantine"), shard.to_owned(), shard.parent().unwrap().to_owned(),
                self.root.join("objects"), self.root.clone(), self.root.join("tmp"),
            ].map(Step::DirSync)
        };
        let mut steps = Vec::new();
        for &child in &self.children { steps.extend(location_syncs(child)); }
        steps.extend([Step::Write, Step::Write]); // Header and first payload write.
        if matches!(self.scenario, Publication::Stream | Publication::File) {
            steps.extend([Step::Write, Step::Write]);
        }
        steps.extend([Step::FileSync, Step::Link]);
        let target = location_syncs(self.target);
        if self.scenario == Publication::Repair {
            steps.extend(target[..2].iter().cloned()); // Sync the quarantine move before relinking.
            steps.push(Step::Link);
        }
        steps.extend(target);
        steps
    }

    fn check(&self, store: &Store, state: FinalName, quarantined: bool, context: &str) -> Vec<PathBuf> {
        let path = object_path(&self.root, self.target);
        let tmp = self.root.join("tmp");
        let leftovers = entries(&tmp);
        let mut output = Vec::new();
        let checked = store.verify(false, &mut output);
        let mut diagnostics = Vec::new();
        match state {
            FinalName::Absent => {
                assert!(matches!(fs::symlink_metadata(&path), Err(e) if e.kind() == ErrorKind::NotFound), "{context}");
                assert!(matches!(store.read(self.target), Err(Error::Missing(r)) if r == self.target), "{context}");
                assert!(!store.contains(self.target).unwrap(), "{context}");
            }
            FinalName::Valid => {
                assert_eq!(store.read(self.target).unwrap(), self.bytes, "{context}");
                assert!(store.contains(self.target).unwrap(), "{context}");
                if self.scenario == Publication::Dedup {
                    assert_eq!(Some(fs::symlink_metadata(&path).unwrap().ino()), self.original_inode, "{context}");
                }
            }
            FinalName::OriginalCorrupt => {
                // Before the quarantine move, only the deliberately damaged
                // original can be invalid, and reads must still reject it.
                assert_eq!(Some(fs::symlink_metadata(&path).unwrap().ino()), self.original_inode, "{context}");
                assert_eq!(fs::read(&path).unwrap(), self.corrupt_bytes, "{context}");
                assert!(matches!(store.read(self.target), Err(Error::Corrupt(r)) if r == self.target), "{context}");
                assert!(matches!(store.contains(self.target), Err(Error::Corrupt(r)) if r == self.target), "{context}");
                diagnostics.push(format!("corrupt {}", self.target));
            }
        }
        for &child in &self.children { assert!(store.contains(child).unwrap(), "{context}: {child}"); }

        assert_eq!(entries(&self.root), ["layout", "objects", "quarantine", "tmp"].map(|p| self.root.join(p)), "{context}");
        let quarantine = self.root.join("quarantine");
        if quarantined {
            let inode = self.original_inode.unwrap();
            let evidence = quarantine.join(format!("{}-{}-{inode:032x}", self.target.kind.name(), self.target.id()));
            assert_eq!(entries(&quarantine), [evidence.clone()], "{context}");
            assert_eq!(fs::symlink_metadata(&evidence).unwrap().ino(), inode, "{context}");
            assert_eq!(fs::read(&evidence).unwrap(), self.corrupt_bytes, "{context}");
        } else {
            assert!(entries(&quarantine).is_empty(), "{context}");
        }

        assert_eq!(entries(&tmp), leftovers, "{context}: check mode must not remove temporaries");
        for file in &leftovers {
            let name = file.file_name().unwrap().to_str().unwrap();
            assert!(name.len() == 32 && name.bytes().all(|b| object::hex_byte(b).is_some()), "{context}: {name}");
            assert!(fs::symlink_metadata(file).unwrap().is_file(), "{context}: {name}");
            diagnostics.push(format!("temporary: tmp/{name}"));
        }
        let mut actual: Vec<_> = std::str::from_utf8(&output).unwrap().lines().collect();
        actual.sort();
        diagnostics.sort();
        assert_eq!(actual, diagnostics, "{context}");
        match state {
            FinalName::OriginalCorrupt => assert!(matches!(checked, Err(Error::Integrity)), "{context}: {checked:?}"),
            _ if !leftovers.is_empty() => assert!(matches!(checked, Err(Error::Temporary)), "{context}: {checked:?}"),
            _ => assert!(checked.is_ok(), "{context}: {checked:?}"),
        }
        leftovers
    }
}

fn publication_failures(scenario: Publication) {
    let fixture = PublicationFixture::new(scenario);
    let store = Store::open(&fixture.root).unwrap();
    let (result, observed) = publication_fault::trace(None, || fixture.publish(&store));
    assert_eq!(result.unwrap(), fixture.target);
    assert_eq!(observed, fixture.expected_steps(), "{scenario:?}: uninterrupted publication");
    let first_link = observed.iter().position(|op| *op == Step::Link).unwrap();
    let last_link = observed.iter().rposition(|op| *op == Step::Link).unwrap();

    for fail_at in 0..observed.len() {
        let fixture = PublicationFixture::new(scenario);
        let expected = fixture.expected_steps();
        let operation = &expected[fail_at];
        let context = format!("{scenario:?}, call {} ({operation:?})", fail_at + 1);
        let store = Store::open(&fixture.root).unwrap();
        let (result, reached) = publication_fault::trace(Some(fail_at), || fixture.publish(&store));
        assert_eq!(reached, expected[..=fail_at], "{context}");
        // Even when the final name is already valid, an I/O failure is not an
        // acknowledgement. Check the exact error, not merely lack of success.
        assert!(matches!(&result, Err(Error::Io(e)) if e.to_string() == publication_fault::MESSAGE),
            "{context}: {result:?}");
        drop(store);

        let quarantined = scenario == Publication::Repair && fail_at > first_link;
        let state = match scenario {
            Publication::Repair if !quarantined => FinalName::OriginalCorrupt,
            Publication::Dedup => FinalName::Valid,
            _ if fail_at > last_link => FinalName::Valid,
            _ => FinalName::Absent,
        };
        let store = Store::open(&fixture.root).unwrap();
        let leftovers = fixture.check(&store, state, quarantined, &context);

        assert_eq!(fixture.publish(&store).unwrap_or_else(|e| panic!("{context}: retry: {e}")), fixture.target);
        drop(store);
        let store = Store::open(&fixture.root).unwrap();
        assert_eq!(fixture.check(&store, FinalName::Valid, scenario == Publication::Repair, &context), leftovers,
            "{context}: retry must remove its own temporary, not abandoned ones");
        // Leftovers, if any, are waste and are removed by the operator.
        for file in leftovers { fs::remove_file(file).unwrap(); }
        store.verify(false, std::io::sink()).unwrap();
    }
}

#[test]
fn publication_faults_blob_bytes() { publication_failures(Publication::Bytes); }
#[test]
fn publication_faults_blob_stream() { publication_failures(Publication::Stream); }
#[test]
fn publication_faults_blob_file() { publication_failures(Publication::File); }
#[test]
fn publication_faults_tree() { publication_failures(Publication::Tree); }
#[test]
fn publication_faults_node() { publication_failures(Publication::Node); }
#[test]
fn publication_faults_valid_deduplication() { publication_failures(Publication::Dedup); }
#[test]
fn publication_faults_corrupt_deduplication() { publication_failures(Publication::Repair); }

#[test]
fn abandoned_temporary_is_reported_but_never_promoted_or_removed() {
    // Returned errors normally run Temp::drop. Plant a complete staged file
    // to exercise the documented treatment of leftovers without killing a process.
    let fixture = PublicationFixture::new(Publication::Bytes);
    let path = fixture.root.join("tmp/0123456789abcdef0123456789abcdef");
    let staged = [b"HOBJ\0".as_slice(), &fixture.bytes].concat();
    fs::write(&path, &staged).unwrap();
    let store = Store::open(&fixture.root).unwrap();
    let context = "abandoned temporary";
    assert_eq!(fixture.check(&store, FinalName::Absent, false, context), [path.clone()]);
    assert_eq!(fixture.publish(&store).unwrap(), fixture.target);
    assert_eq!(fixture.check(&store, FinalName::Valid, false, context), [path.clone()]);
    assert_eq!(fs::read(&path).unwrap(), staged);
    fs::remove_file(path).unwrap();
    store.verify(false, std::io::sink()).unwrap();
}
