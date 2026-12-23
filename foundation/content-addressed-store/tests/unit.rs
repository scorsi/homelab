use crate::{Error, Hasher, Kind, Ref, Store, hash, object};
use crate::publish::publication_fault::{self, Step};
use std::{fs, io::ErrorKind, os::unix::fs::{MetadataExt, PermissionsExt}, path::{Path, PathBuf}};

#[path = "canonical.rs"]
mod canonical;
#[path = "import.rs"]
mod import;

#[test]
fn streaming_at_block_and_chunk_boundaries() {
    // This checks self-consistency with empty updates; the official vectors in
    // canonical::official_blake3_vectors are the known-answer oracle.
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
        assert_eq!(fs::metadata(&file).unwrap().mode() & 0o7777, mode);
        store.import(&source).unwrap().id()
    };

    let regular = import_id(0o644);
    assert_eq!(import_id(0o654), regular); // Add group execute.
    assert_eq!(import_id(0o645), regular); // Add other execute.
    assert_eq!(import_id(0o655), regular); // Add both.
    assert_eq!(import_id(0o400), regular); // Remove write and all group/other access.
    assert_eq!(import_id(0o1612), regular); // Sticky, group execute and other write.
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
fn verify_reports_a_missing_kind_directory_with_its_referencing_tree() {
    use object::{Entry, EntryValue, Object};
    let scratch = Scratch::new();
    let path = scratch.0.join("store");
    Store::create(&path, 1, "b3", "none").unwrap();
    let store = Store::open(&path).unwrap();
    let blob = store.put_bytes(Kind::Blob, b"leaf").unwrap();
    let tree = store.put_object(&Object::Tree(vec![
        Entry { name: b"file".to_vec(), value: EntryValue::File { executable: false, reference: blob } },
    ])).unwrap();
    fs::remove_dir_all(path.join("objects/blob")).unwrap();

    let mut output = Vec::new();
    let result = store.verify(false, &mut output);
    let output = std::str::from_utf8(&output).unwrap();
    assert!(matches!(result, Err(Error::Integrity)), "{result:?}: {output}");
    let reference_report = format!("missing directory: objects/blob (referenced by {tree})");
    assert!(output.lines().any(|line| line == reference_report), "{output}");
    assert!(output.lines().any(|line| line == "missing directory: objects/blob"), "{output}");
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
fn abi_put_node_leaves_reference_untouched_after_publication_io_failure() {
    use crate::c_abi::*;
    use std::{os::unix::ffi::OsStrExt, ptr};

    let scratch = Scratch::new();
    let root = fs::canonicalize(&scratch.0).unwrap();
    // The empty node's canonical bytes are HCAS 03 01 00000000 00000000.
    // Its digest was computed independently with Zig's BLAKE3.
    let expected = [
        3, 14, 0, 0, 0, 0, 0, 0, 0, 1,
        0x10, 0x2e, 0xb7, 0x2e, 0xda, 0x0d, 0xd5, 0xd6,
        0xcf, 0xdd, 0x78, 0xd5, 0x7d, 0xff, 0xd0, 0xfe,
        0x53, 0x7f, 0x6c, 0xaa, 0xd5, 0x00, 0x69, 0xe0,
        0x23, 0xc8, 0xc7, 0xc7, 0x58, 0x0c, 0xb4, 0xe8,
    ];
    let mut fail_at = None;
    for instance in ["control", "fault"] {
        let path = root.join(instance);
        Store::create(&path, 1, "b3", "none").unwrap();
        let path = path.as_os_str().as_bytes();
        let mut handle = ptr::null_mut();
        let mut error = ptr::null_mut();
        assert_eq!(unsafe { hlab_cas_store_open(path.as_ptr(), path.len(), &mut handle, &mut error) }, 0);
        assert!(error.is_null());

        let mut output = [0xa5u8; 42];
        let (status, steps) = publication_fault::trace(fail_at, || unsafe {
            hlab_cas_put_node(handle, ptr::null(), 0, ptr::null(), 0, output.as_mut_ptr().cast(), &mut error)
        });
        if let Some(at) = fail_at {
            assert_eq!(status, 2, "the dir sync after link must fail as HLAB_CAS_ERR_IO");
            assert!(matches!(steps.get(at), Some(Step::DirSync(_))));
            assert_eq!(output, [0xa5; 42]);
            assert!(!error.is_null());
            assert_eq!(unsafe { hlab_cas_error_code(error) }, 2);
            unsafe { hlab_cas_error_free(error) };
            assert_eq!(unsafe {
                hlab_cas_put_node(handle, ptr::null(), 0, ptr::null(), 0, output.as_mut_ptr().cast(), ptr::null_mut())
            }, 0, "retry after publication I/O failure");
        } else {
            assert_eq!(status, 0);
            assert!(error.is_null());
            let link = steps.iter().position(|step| *step == Step::Link).unwrap();
            fail_at = Some(link + 1);
        }
        assert_eq!(output, expected);
        unsafe { hlab_cas_store_close(handle) };
    }
}

mod abi_allocations {
    use super::{Kind, Scratch, Store, fs, object::{Entry, EntryValue, Object}};
    use crate::c_abi::*;
    use std::{alloc::{GlobalAlloc, Layout, System}, cell::RefCell, os::unix::ffi::OsStrExt, ptr};

    struct Probe {
        calls: usize,
        live_blocks: isize,
        live_bytes: isize,
        fail_at: usize,
        failed: bool,
        addresses: [usize; 128],
    }

    thread_local! {
        // No allocation in the bookkeeping. Other test threads delegate to
        // System without recording or injecting failures.
        static PROBE: RefCell<Option<Probe>> = const { RefCell::new(None) };
    }

    struct Allocator;

    #[global_allocator]
    static ALLOCATOR: Allocator = Allocator;

    unsafe impl GlobalAlloc for Allocator {
        unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
            let fail = PROBE.try_with(|probe| {
                let mut probe = probe.borrow_mut();
                let Some(probe) = probe.as_mut() else { return false; };
                probe.calls += 1;
                let fail = probe.calls == probe.fail_at;
                probe.failed |= fail;
                fail
            }).unwrap_or(false);
            if fail { return ptr::null_mut(); }

            let address = unsafe { System.alloc(layout) };
            if !address.is_null() {
                let _ = PROBE.try_with(|probe| {
                    if let Some(probe) = probe.borrow_mut().as_mut() {
                        probe.live_blocks += 1;
                        probe.live_bytes += layout.size() as isize;
                        if let Some(slot) = probe.addresses.get_mut(probe.calls - 1) {
                            *slot = address.addr();
                        }
                    }
                });
            }
            address
        }

        unsafe fn dealloc(&self, address: *mut u8, layout: Layout) {
            let _ = PROBE.try_with(|probe| {
                if let Some(probe) = probe.borrow_mut().as_mut() {
                    probe.live_blocks -= 1;
                    probe.live_bytes -= layout.size() as isize;
                }
            });
            unsafe { System.dealloc(address, layout) };
        }
    }

    fn measure<T>(label: &str, fail_at: usize, call: impl FnOnce() -> T) -> (T, usize) {
        struct Reset;
        impl Drop for Reset {
            fn drop(&mut self) { PROBE.with(|probe| { probe.take(); }); }
        }
        assert!(PROBE.with(|probe| probe.replace(Some(Probe {
            calls: 0, live_blocks: 0, live_bytes: 0, fail_at, failed: false, addresses: [0; 128],
        }))).is_none());
        let _reset = Reset;
        let result = call();
        let observed = PROBE.with(|probe| probe.take().unwrap());
        assert_eq!(observed.failed, fail_at != 0, "{label}: requested allocation was not reached");
        assert_eq!((observed.live_blocks, observed.live_bytes), (0, 0), "{label}: live blocks and bytes");
        (result, observed.calls)
    }

    fn allocated_at<T>(address: *const T) -> usize {
        assert!(!address.is_null());
        let position = PROBE.with(|probe| probe.borrow().as_ref().and_then(|probe|
            probe.addresses.iter().rposition(|&candidate| candidate == address.addr())));
        position.expect("store allocation was not recorded") + 1
    }

    struct Fixture {
        scratch: Scratch,
        store: *mut Store,
        blob: [u8; 42],
        node: [u8; 42],
        tree: [u8; 42],
        populated_tree: [u8; 42],
    }

    impl Fixture {
        fn new() -> Self {
            let scratch = Scratch::new();
            let root = fs::canonicalize(&scratch.0).unwrap().join("store");
            Store::create(&root, 1, "b3", "none").unwrap();
            let instance = Store::open(&root).unwrap();
            let blob = instance.put_bytes(Kind::Blob, b"\0").unwrap();
            let node = instance.put_object(&Object::Node {
                refs: vec![blob], payload: b"payload".to_vec(),
            }).unwrap().encode();
            let tree = instance.put_object(&Object::Tree(vec![])).unwrap();
            let populated_tree = instance.put_object(&Object::Tree(vec![
                Entry { name: b"child".to_vec(), value: EntryValue::Directory(tree) },
                Entry { name: b"file".to_vec(), value: EntryValue::File { executable: false, reference: blob } },
                Entry { name: b"link".to_vec(), value: EntryValue::Symlink(b"../".to_vec()) },
            ])).unwrap().encode();
            let path = root.as_os_str().as_bytes();
            let mut store = ptr::null_mut();
            assert_eq!(unsafe { hlab_cas_store_open(path.as_ptr(), path.len(), &mut store, ptr::null_mut()) }, 0);
            Self { scratch, store, blob: blob.encode(), node, tree: tree.encode(), populated_tree }
        }
    }

    impl Drop for Fixture {
        fn drop(&mut self) { unsafe { hlab_cas_store_close(self.store) }; }
    }

    fn check_error(label: &str, call: impl FnOnce(*mut *mut ErrorObject) -> i32) {
        measure(label, 0, || {
            let mut error = ptr::null_mut();
            assert_eq!(call(&mut error), 1, "{label}");
            allocated_at(error);
            unsafe { hlab_cas_error_free(error) };
        });
    }

    #[test]
    fn abi_operations_release_buffers_errors_and_temporaries() {
        let case = Fixture::new();
        let dest = fs::canonicalize(&case.scratch.0).unwrap().join("materialized");
        let dest = dest.as_os_str().as_bytes();
        let mut out = [0; 42];
        let mut refs = ptr::null_mut();
        let mut payload = ptr::null_mut();

        measure("put_tree success", 0, || unsafe {
            assert_eq!(hlab_cas_put_tree(case.store, ptr::null(), 0, &mut out, ptr::null_mut()), 0);
        });
        check_error("put_tree error", |error| unsafe {
            hlab_cas_put_tree(case.store, ptr::null(), 1, &mut out, error)
        });
        measure("put_node success", 0, || unsafe {
            assert_eq!(hlab_cas_put_node(case.store, case.blob.as_ptr(), 1, b"x".as_ptr(), 1,
                                        &mut out, ptr::null_mut()), 0);
        });
        check_error("put_node error", |error| unsafe {
            hlab_cas_put_node(case.store, ptr::null(), 1, ptr::null(), 0, &mut out, error)
        });
        measure("read_node success and releases", 0, || unsafe {
            assert_eq!(hlab_cas_read_node(case.store, &case.node, &mut refs, &mut payload, ptr::null_mut()), 0);
            allocated_at(refs);
            allocated_at(payload);
            hlab_cas_bytes_free(refs);
            hlab_cas_bytes_free(payload);
        });
        check_error("read_node error", |error| unsafe {
            hlab_cas_read_node(case.store, &case.blob, &mut refs, &mut payload, error)
        });
        measure("closure success and release", 0, || unsafe {
            assert_eq!(hlab_cas_closure(case.store, &case.blob, &mut refs, ptr::null_mut()), 0);
            allocated_at(refs);
            hlab_cas_bytes_free(refs);
        });
        check_error("closure error", |error| unsafe {
            hlab_cas_closure(case.store, ptr::null(), &mut refs, error)
        });
        measure("materialize_tree success", 0, || unsafe {
            assert_eq!(hlab_cas_materialize_tree(case.store, &case.tree, dest.as_ptr(), dest.len(),
                                                1, ptr::null_mut()), 0);
        });
        check_error("materialize_tree error", |error| unsafe {
            hlab_cas_materialize_tree(case.store, &case.blob, dest.as_ptr(), dest.len(), 1, error)
        });
    }

    #[test]
    fn abi_buffer_allocation_failures_return_memory_and_leave_outputs_untouched() {
        let case = Fixture::new();
        // Locate the allocations of the returned handles from an uninterrupted
        // call rather than depending on the number of temporary allocations.
        let ((node_refs, node_payload), _) = measure("locate node buffers", 0, || unsafe {
            let (mut refs, mut payload) = (ptr::null_mut(), ptr::null_mut());
            assert_eq!(hlab_cas_read_node(case.store, &case.node, &mut refs, &mut payload, ptr::null_mut()), 0);
            let positions = (allocated_at(refs), allocated_at(payload));
            hlab_cas_bytes_free(refs);
            hlab_cas_bytes_free(payload);
            positions
        });
        let (closure_refs, _) = measure("locate closure buffer", 0, || unsafe {
            let mut refs = ptr::null_mut();
            assert_eq!(hlab_cas_closure(case.store, &case.blob, &mut refs, ptr::null_mut()), 0);
            let position = allocated_at(refs);
            hlab_cas_bytes_free(refs);
            position
        });
        let sentinel = ptr::dangling_mut::<BytesObject>();
        for (label, fail_at) in [("read_node refs buffer", node_refs), ("read_node payload buffer", node_payload),
                                 ("closure refs buffer", closure_refs)] {
            measure(label, fail_at, || unsafe {
                let (mut refs, mut payload, mut error) = (sentinel, sentinel, ptr::null_mut());
                let status = if label.starts_with("read_node") {
                    hlab_cas_read_node(case.store, &case.node, &mut refs, &mut payload, &mut error)
                } else {
                    hlab_cas_closure(case.store, &case.blob, &mut refs, &mut error)
                };
                assert_eq!(status, 5, "{label}: expected HLAB_CAS_ERR_MEMORY");
                assert_eq!(refs, sentinel, "{label}: refs output was written");
                assert_eq!(payload, sentinel, "{label}: payload output was written");
                assert!(!error.is_null(), "{label}");
                assert_eq!(hlab_cas_error_code(error), 5, "{label}");
                hlab_cas_error_free(error);
            });
        }
    }

    #[test]
    fn abi_read_tree_releases_allocations_and_reports_failure_to_allocate_a_tree() {
        let case = Fixture::new();
        for (label, reference) in [("empty tree", &case.tree), ("populated tree", &case.populated_tree)] {
            // Locate the returned object's allocation without counting or failing
            // the standard library's internal allocations, which may abort.
            let (tree_allocation, _) = measure(label, 0, || unsafe {
                let mut tree = ptr::null_mut();
                assert_eq!(hlab_cas_read_tree(case.store, reference, &mut tree, ptr::null_mut()), 0);
                let position = allocated_at(tree);
                hlab_cas_tree_free(tree);
                position
            });
            for request_error in [true, false] {
                measure(label, tree_allocation, || unsafe {
                    let sentinel = ptr::dangling_mut();
                    let mut tree = sentinel;
                    let mut error = ptr::null_mut();
                    let out_error = if request_error { &mut error } else { ptr::null_mut() };
                    assert_eq!(hlab_cas_read_tree(case.store, reference, &mut tree, out_error), 5,
                               "{label}: expected HLAB_CAS_ERR_MEMORY");
                    assert_eq!(tree, sentinel, "{label}: tree output was written");
                    if request_error {
                        assert!(!error.is_null(), "{label}");
                        assert_eq!(hlab_cas_error_code(error), 5, "{label}");
                        hlab_cas_error_free(error);
                    }
                });
            }
        }
    }

    #[test]
    fn abi_read_node_rejects_an_aliased_slot_without_allocating() {
        let case = Fixture::new();
        let sentinel = ptr::dangling_mut::<BytesObject>();
        let mut slot = sentinel;
        // Do not request an error object, so argument rejection needs no allocation.
        let (status, attempts) = measure("read_node aliased output", 0, || unsafe {
            hlab_cas_read_node(case.store, &case.node, &mut slot, &mut slot, ptr::null_mut())
        });
        assert_eq!(status, 1, "read_node aliased output: expected HLAB_CAS_ERR_INVALID");
        assert_eq!(slot, sentinel);
        assert_eq!(attempts, 0);
    }
}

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
