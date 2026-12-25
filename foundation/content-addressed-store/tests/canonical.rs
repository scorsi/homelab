use super::Scratch;
use crate::{Hasher, Kind, Ref, hash, hash_file, hash_stream, object::{self, Entry, EntryValue, Object}};
use std::{fs, ops::Range};

const VECTORS: &str = include_str!("canonical.tsv");
const BLAKE3_VECTORS: &str = include_str!("blake3-official.tsv");

fn unhex(hex: &str) -> Vec<u8> {
    if hex == "-" { return vec![]; }
    assert_eq!(hex.len() % 2, 0);
    hex.as_bytes().chunks_exact(2)
        .map(|pair| u8::from_str_radix(std::str::from_utf8(pair).unwrap(), 16).unwrap())
        .collect()
}

fn vectors() -> Vec<(Kind, Vec<u8>, &'static str)> {
    let rows: Vec<_> = VECTORS.trim_end_matches('\n').lines().collect();
    let kinds = [Kind::Blob, Kind::Blob, Kind::Tree, Kind::Node];
    assert_eq!(rows.len(), kinds.len());
    kinds.into_iter().zip(rows).map(|(kind, row)| {
        let [_, encoded, id]: [&str; 3] =
            row.split('\t').collect::<Vec<_>>().try_into().expect("expected three vector fields");
        (kind, unhex(encoded), id)
    }).collect()
}

#[test]
fn published_canonical_vectors() {
    for (kind, bytes, id) in vectors() {
        let reference = Ref::identify(kind, &bytes);
        assert_eq!(reference.id(), id);
        assert_eq!(Ref::decode(&reference.encode()), Some(reference));
        assert_eq!(Ref::parse(&reference.to_string()), Some(reference));
        let decoded = object::decode(kind, &bytes).unwrap();
        assert_eq!(object::encode(&decoded).unwrap(), bytes);
    }
}

const TABLE_HEADER: &str = "| Object | Canonical hex | Id |";

#[test]
fn published_table_matches_fixture() {
    // The table is each line from its header to the next empty line, as sed prints it.
    let document = fs::read_to_string("docs/canonical.md").expect("read docs/canonical.md");
    let mut published: Vec<(usize, &str)> = Vec::new();
    let mut inside = false;
    for (index, line) in document.lines().enumerate() {
        inside |= line == TABLE_HEADER;
        if inside {
            published.push((index + 1, line));
            inside = !line.is_empty();
        }
    }
    // Trailing empty lines are not part of the table.
    while published.last().is_some_and(|(_, line)| line.is_empty()) {
        published.pop();
    }

    let mut expected = vec![TABLE_HEADER.to_string(), "|---|---|---|".to_string()];
    expected.extend(VECTORS.lines().map(|row| {
        let [name, hex, id]: [&str; 3] =
            row.split('\t').collect::<Vec<_>>().try_into().expect("expected three vector fields");
        format!("| {name} | `{hex}` | `{id}` |")
    }));
    for index in 0..expected.len().max(published.len()) {
        let want = expected.get(index).map(String::as_str);
        let found = published.get(index).copied();
        if want != found.map(|(_, line)| line) {
            // The first differing line; past the end of the table, the line after its last one.
            let number = found.map_or_else(|| published.last().map_or(1, |(n, _)| n + 1), |(n, _)| n);
            panic!("docs/canonical.md:{number}: known-answer table differs from tests/canonical.tsv: \
                    expected {:?}, found {:?}", want.unwrap_or("<end of table>"),
                    found.map_or("<end of table>", |(_, line)| line));
        }
    }

    // Each fixture id is the BLAKE3 digest of the bytes it names, decoded here from the hex.
    for row in VECTORS.lines() {
        let [name, hex, id]: [&str; 3] =
            row.split('\t').collect::<Vec<_>>().try_into().expect("expected three vector fields");
        let well_formed = hex == "-"
            || (!hex.is_empty() && hex.len() % 2 == 0
                && hex.bytes().all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b)));
        assert!(well_formed, "tests/canonical.tsv: {name}: hex is not lowercase byte pairs or '-'");
        let digest = object::hex(&hash(&unhex(hex)));
        assert_eq!(id, format!("b3:{digest}"), "tests/canonical.tsv: hash disagrees with known answer for {name}");
    }
}

#[test]
fn official_blake3_vectors() {
    const SEED: u64 = 0x31a7_4be2_9c6f_083d;
    let scratch = Scratch::new();
    let path = scratch.0.join("blob");
    assert_eq!(BLAKE3_VECTORS.lines().count(), 35);
    for row in BLAKE3_VECTORS.lines() {
        let (length, expected) = row.split_once('\t').expect("expected length and digest");
        let len: usize = length.parse().expect("expected decimal input length");
        let data: Vec<u8> = (0..len).map(|i| (i % 251) as u8).collect();
        assert_eq!(object::hex(&hash(&data)), expected, "{len} bytes, one shot");
        for split in [1, 7, 63, 64, 65, 1023, 1024, 1025] {
            let mut hasher = Hasher::new();
            for part in data.chunks(split) { hasher.update(part); }
            assert_eq!(object::hex(&hasher.finish()), expected, "{len} bytes, split {split}");
        }

        let mut generator = Generator(SEED);
        let mut hasher = Hasher::new();
        let mut tail = data.as_slice();
        while !tail.is_empty() {
            let split = (1 + (generator.next() % 2048) as usize).min(tail.len());
            let (part, rest) = tail.split_at(split);
            hasher.update(part);
            tail = rest;
        }
        assert_eq!(object::hex(&hasher.finish()), expected, "{len} bytes, random splits, seed {SEED:#018x}");

        fs::write(&path, &data).unwrap();
        let id = format!("b3:{expected}");
        for (api, result) in [("hash_stream", hash_stream(data.as_slice())), ("hash_file", hash_file(&path))] {
            let reference = result.unwrap_or_else(|e| panic!("{len} bytes, {api}: {e}"));
            assert_eq!(reference.kind, Kind::Blob, "{len} bytes, {api}");
            assert_eq!(reference.size, len as u64, "{len} bytes, {api}");
            assert_eq!(reference.id(), id, "{len} bytes, {api}");
        }
    }
}

fn tree_bytes(count: u32) -> Vec<u8> {
    [b"HCAS\x02\x01".as_slice(), &count.to_le_bytes()].concat()
}

fn node_bytes(count: u32) -> Vec<u8> {
    [b"HCAS\x03\x01".as_slice(), &count.to_le_bytes()].concat()
}

fn symlink_entry(name: &[u8], target: &[u8]) -> Vec<u8> {
    [&[name.len().try_into().unwrap()], name, &[3], &(target.len() as u16).to_le_bytes(), target].concat()
}

// For these particular fixtures, only the fields listed here can change in
// place. No alternate length/count can describe the same remaining bytes.
enum Mutable {
    Opaque(Range<usize>), // Reference size or digest, or node payload.
    Target(Range<usize>),
    Name(Range<usize>, &'static [u8], Option<&'static [u8]>), // Previous and next names.
    FileType(usize),
    NodeRefKind(usize),
}

impl Mutable {
    fn allows(&self, bytes: &[u8], at: usize) -> bool {
        match self {
            Self::Opaque(range) => range.contains(&at),
            Self::Target(range) => range.contains(&at) && bytes[at] != 0,
            Self::Name(range, prev, next) => {
                let name = &bytes[range.clone()];
                range.contains(&at) && name > *prev && next.is_none_or(|next| name < next)
                    && !matches!(name, b"." | b"..") && !name.iter().any(|b| [0, b'/'].contains(b))
            }
            Self::FileType(pos) => at == *pos && matches!(bytes[at], 0 | 1),
            Self::NodeRefKind(pos) => at == *pos && matches!(bytes[at], 1..=3),
        }
    }
}

fn ref_mutations(at: usize) -> [Mutable; 2] {
    [Mutable::Opaque(at + 1..at + 9), Mutable::Opaque(at + 10..at + 42)]
}

#[test]
fn strict_decoder_under_systematic_byte_mutations() {
    use Mutable::*;
    let vectors = vectors();
    let (_, vector_tree, tree_id) = &vectors[2];
    let (_, vector_node, node_id) = &vectors[3];
    let blob_wire = &vector_node[10..52]; // Published reference to the one-zero-byte blob.
    let tree_wire = [&b"\x02\x13\0\0\0\0\0\0\0\x01"[..], &unhex(&tree_id[3..])].concat();
    let node_wire = [&b"\x03\x3a\0\0\0\0\0\0\0\x01"[..], &unhex(&node_id[3..])].concat();
    let mixed = [
        tree_bytes(3).as_slice(), b"\x01a\x00", blob_wire, b"\x02ab\x02", &tree_wire, b"\x01z\x03\x03\0../",
    ].concat();
    let longest = [tree_bytes(1).as_slice(), b"\xff", &[b'x'; 255], b"\x01", blob_wire].concat();
    let multiple = [
        &node_bytes(4), blob_wire, &tree_wire, &node_wire, blob_wire, b"\x04\0\0\0\x00\xff\x80\x00",
    ].concat();

    let mut node_vector_fields = vec![NodeRefKind(10), Opaque(56..58)];
    node_vector_fields.extend(ref_mutations(10));
    let mut mixed_fields = vec![
        Name(11..12, b"", Some(b"ab")), FileType(12), Name(56..58, b"a", Some(b"z")),
        Name(102..103, b"ab", None), Target(106..109),
    ];
    mixed_fields.extend(ref_mutations(13));
    mixed_fields.extend(ref_mutations(59));
    let mut longest_fields = vec![Name(11..266, b"", None), FileType(266)];
    longest_fields.extend(ref_mutations(267));
    let mut multiple_fields = vec![Opaque(182..186)];
    for start in [10, 52, 94, 136] {
        multiple_fields.push(NodeRefKind(start));
        multiple_fields.extend(ref_mutations(start));
    }

    let cases: [(&str, Kind, &[u8], Vec<Mutable>); 5] = [
        ("published tree", Kind::Tree, vector_tree, vec![Name(11..13, b"", None), Target(16..19)]),
        ("published node", Kind::Node, vector_node, node_vector_fields),
        ("mixed tree", Kind::Tree, &mixed, mixed_fields),
        ("255-byte name", Kind::Tree, &longest, longest_fields),
        ("multiple references", Kind::Node, &multiple, multiple_fields),
    ];
    let masks = [1, 2, 4, 8, 16, 32, 64, 128, 255];
    let (mut accepted, mut flips, mut truncations, mut insertions) = (0, 0, 0, 0);
    for (label, kind, bytes, fields) in cases {
        let original = object::decode(kind, bytes).unwrap_or_else(|| panic!("{label}: invalid fixture"));
        assert_eq!(object::encode(&original).as_deref(), Some(bytes), "{label}");
        for at in 0..bytes.len() {
            assert!(object::decode(kind, &bytes[..at]).is_none(), "{label}: truncated to {at} bytes");
            truncations += 1;
            for mask in masks {
                let mut mutated = bytes.to_vec();
                mutated[at] ^= mask;
                let expected = fields.iter().any(|field| field.allows(&mutated, at));
                let decoded = object::decode(kind, &mutated);
                assert_eq!(decoded.is_some(), expected, "{label}: byte {at}, XOR {mask:#04x}");
                if let Some(decoded) = decoded {
                    assert_ne!(decoded, original, "{label}: byte {at}, XOR {mask:#04x}");
                    assert_eq!(object::encode(&decoded).as_deref(), Some(mutated.as_slice()),
                        "{label}: byte {at}, XOR {mask:#04x}");
                    accepted += 1;
                }
                flips += 1;
            }
        }
        for at in 0..=bytes.len() {
            let mut mutated = bytes.to_vec();
            mutated.insert(at, 0);
            assert!(object::decode(kind, &mutated).is_none(), "{label}: inserted NUL at {at}");
            insertions += 1;
        }
    }
    println!("{accepted}/{flips} XOR mutations valid; rejected {truncations} truncations and {insertions} insertions");
}

#[test]
fn strict_decoder_rejects_invalid_fields() {
    let tree = [tree_bytes(1), symlink_entry(b"a", b"x")].concat();
    let node = [node_bytes(0).as_slice(), b"\x01\0\0\0\xff"].concat();
    for (label, at, byte) in [
        ("magic", 0, b'X'), ("kind", 4, 3), ("version", 5, 2),
        ("too few entries", 6, 0), ("too many entries", 6, 2), ("entry limit", 8, 0x10),
        ("unknown entry type", 12, 4),
    ] {
        let mut bad = tree.clone();
        bad[at] = byte;
        assert!(object::decode(Kind::Tree, &bad).is_none(), "{label}");
    }
    for (label, bytes) in [
        ("duplicate", [tree_bytes(2), symlink_entry(b"a", b"x"), symlink_entry(b"a", b"y")].concat()),
        ("unsorted", [tree_bytes(2), symlink_entry(b"aa", b"x"), symlink_entry(b"a", b"y")].concat()),
        ("trailing byte", [&tree, &[0][..]].concat()),
    ] {
        assert!(object::decode(Kind::Tree, &bytes).is_none(), "{label}");
    }
    // Linux never supplies these directory-entry names to import.
    for name in [b"".as_slice(), b".", b"..", b"a/b", b"a\0b"] {
        let bytes = [tree_bytes(1), symlink_entry(name, b"target")].concat();
        assert!(object::decode(Kind::Tree, &bytes).is_none(), "invalid name {name:?}");
    }
    for target in [b"".as_slice(), b"x\0y"] {
        let bytes = [tree_bytes(1), symlink_entry(b"symlink", target)].concat();
        assert!(object::decode(Kind::Tree, &bytes).is_none(), "invalid target {target:?}");
    }
    // An entire 42-byte ref is present; only its kind/algorithm is under test.
    for (label, entry_type, reference_kind, algorithm) in [
        ("non-blob file", 0, 2, 1), ("non-blob executable", 1, 3, 1),
        ("non-tree directory", 2, 1, 1), ("unknown reference kind", 0, 4, 1),
        ("unknown reference algorithm", 0, 1, 2),
    ] {
        let mut bytes = [tree_bytes(1).as_slice(), b"\x01a", &[entry_type], &[0; 42]].concat();
        bytes[13] = reference_kind;
        bytes[22] = algorithm;
        assert!(object::decode(Kind::Tree, &bytes).is_none(), "{label}");
    }
    let mut many_refs = [node_bytes(2).as_slice(), &[0; 84], b"\x01\0\0\0\xff"].concat();
    many_refs[10] = 1;
    many_refs[19] = 1;
    many_refs[52] = 3;
    many_refs[61] = 1;
    assert!(object::decode(Kind::Node, &many_refs).is_some());
    for (label, at, byte) in [
        ("too few references", 6, 1), ("too many references", 6, 3),
        ("unknown reference kind", 52, 0), ("unknown reference algorithm", 61, 0),
        ("too short payload length", 94, 0), ("too long payload length", 94, 2),
    ] {
        let mut bad = many_refs.clone();
        bad[at] = byte;
        assert!(object::decode(Kind::Node, &bad).is_none(), "{label}");
    }
    assert!(object::decode(Kind::Node, &[node, vec![0]].concat()).is_none(), "trailing node byte");
}

#[test]
fn canonical_name_and_symlink_target_limits() {
    let tree = |n, len| Object::Tree(vec![Entry {
        name: vec![b'n'; n], value: EntryValue::Symlink(vec![b't'; len]),
    }]);
    // A name length of 256 cannot be represented in the wire's u8.
    assert!(object::encode(&tree(256, 1)).is_none());
    let name = [b'n'; 255];
    let target = [b't'; 4095];
    let bytes = [tree_bytes(1), symlink_entry(&name, &target)].concat();
    assert_eq!(object::encode(&tree(255, 4095)).as_deref(), Some(bytes.as_slice()));
    assert_eq!(object::decode(Kind::Tree, &bytes), Some(tree(255, 4095)));
    let bad = [tree_bytes(1), symlink_entry(&name, &[b't'; 4096])].concat();
    assert!(object::decode(Kind::Tree, &bad).is_none());
    assert!(object::encode(&tree(255, 4096)).is_none());
}

// Fixed xorshift64 state, no host entropy or external dependency.
struct Generator(u64);

impl Generator {
    fn next(&mut self) -> u64 {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        self.0
    }

    fn bytes(&mut self, len: usize) -> Vec<u8> { (0..len).map(|_| self.next() as u8).collect() }

    fn reference(&mut self, kind_tag: u8, wire: &mut Vec<u8>) -> Ref {
        let size = self.next();
        let digest: [u8; 32] = self.bytes(32).try_into().unwrap();
        wire.push(kind_tag);
        wire.extend(size.to_le_bytes());
        wire.push(1);
        wire.extend(digest);
        let kind = [Kind::Blob, Kind::Tree, Kind::Node][kind_tag as usize - 1];
        Ref { kind, size, digest }
    }

    fn tree(&mut self) -> (Object, Vec<u8>) {
        let count = (self.next() % 16) as u8;
        let mut wire = tree_bytes(count.into());
        let mut entries = Vec::new();
        for index in 0..count {
            // Distinct increasing first bytes impose bytewise order; suffixes
            // vary in length and include opaque bytes.
            let len = (self.next() % 255) as usize;
            let mut name = vec![b'a' + index];
            name.extend(self.bytes(len).into_iter().map(|b| if matches!(b, b'/' | 0) { b'_' } else { b }));
            let tag = (self.next() % 4) as u8;
            let value = if tag == 3 {
                let len = (self.next() % 64 + 1) as usize;
                let target: Vec<_> = self.bytes(len).into_iter().map(|b| b.max(1)).collect();
                wire.extend(symlink_entry(&name, &target));
                EntryValue::Symlink(target)
            } else {
                wire.push(name.len() as u8);
                wire.extend(&name);
                wire.push(tag);
                if tag == 2 { EntryValue::Directory(self.reference(2, &mut wire)) }
                else { EntryValue::File { executable: tag == 1, reference: self.reference(1, &mut wire) } }
            };
            entries.push(Entry { name, value });
        }
        (Object::Tree(entries), wire)
    }

    fn node(&mut self) -> (Object, Vec<u8>) {
        let count = (self.next() % 16) as u32;
        let mut wire = node_bytes(count);
        let refs = (0..count).map(|_| {
            let kind_tag = (self.next() % 3 + 1) as u8;
            self.reference(kind_tag, &mut wire)
        }).collect();
        let len = (self.next() % 256) as usize;
        let payload = self.bytes(len);
        wire.extend((len as u32).to_le_bytes());
        wire.extend(&payload);
        (Object::Node { refs, payload }, wire)
    }
}

#[test]
fn generated_valid_objects_round_trip_against_wire_bytes() {
    const SEED: u64 = 0x0813_26bd_e702_fa13;
    let mut generator = Generator(SEED);
    for n in 0..256 {
        for (original, wire) in [generator.tree(), generator.node()] {
            let kind = original.kind();
            let context = format!("seed {SEED:#018x}, case {n}, {kind:?}");
            let encoded = object::encode(&original).unwrap_or_else(|| panic!("{context}: cannot encode"));
            assert_eq!(encoded, wire, "{context}: independent wire bytes");
            assert_eq!(object::decode(kind, &encoded), Some(original), "{context}: object round trip");
            let decoded = object::decode(kind, &wire).unwrap_or_else(|| panic!("{context}: cannot decode"));
            assert_eq!(object::encode(&decoded), Some(wire), "{context}: wire round trip");
        }
    }
}
