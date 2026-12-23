use super::digest::{Digest, hash};
use std::fmt;

#[derive(Clone, Copy, Debug, Eq, Ord, PartialEq, PartialOrd)]
pub enum Kind { Blob = 1, Tree, Node }

impl Kind {
    pub const ALL: [Self; 3] = [Self::Blob, Self::Tree, Self::Node];
    pub fn parse(name: &str) -> Option<Self> {
        Self::ALL.into_iter().find(|k| k.name() == name)
    }
    pub fn name(self) -> &'static str {
        match self { Self::Blob => "blob", Self::Tree => "tree", Self::Node => "node" }
    }
}

pub fn hex(bytes: &[u8]) -> String {
    const DIGITS: &[u8] = b"0123456789abcdef";
    let mut text = String::with_capacity(bytes.len() * 2);
    for &byte in bytes {
        text.push(DIGITS[(byte >> 4) as usize] as char);
        text.push(DIGITS[(byte & 15) as usize] as char);
    }
    text
}

pub fn hex_byte(s: u8) -> Option<u8> {
    match s {
        b'0'..=b'9' => Some(s - b'0'),
        b'a'..=b'f' => Some(s - b'a' + 10),
        _ => None,
    }
}

pub fn parse_id(id: &str) -> Option<Digest> {
    let raw = id.strip_prefix("b3:")?.as_bytes();
    if raw.len() != 64 { return None; }
    let mut digest = [0; 32];
    for (out, pair) in digest.iter_mut().zip(raw.chunks_exact(2)) {
        *out = (hex_byte(pair[0])? << 4) | hex_byte(pair[1])?;
    }
    Some(digest)
}

#[derive(Clone, Copy, Debug, Eq, Ord, PartialEq, PartialOrd)]
pub struct Ref {
    pub kind: Kind,
    pub size: u64,
    pub digest: Digest,
}

impl Ref {
    pub fn identify(kind: Kind, bytes: &[u8]) -> Self {
        Self { kind, size: bytes.len() as u64, digest: hash(bytes) }
    }
    pub fn parse(s: &str) -> Option<Self> {
        let (kind, rest) = s.split_once(',')?;
        let (size, id) = rest.split_once(',')?;
        if (size.len() > 1 && size.starts_with('0')) || !size.bytes().all(|b| b.is_ascii_digit()) {
            return None;
        }
        Some(Self { kind: Kind::parse(kind)?, size: size.parse().ok()?, digest: parse_id(id)? })
    }
    pub fn id(self) -> String { format!("b3:{}", hex(&self.digest)) }
    pub fn encode(self) -> [u8; 42] {
        let mut output = [0; 42];
        output[0] = self.kind as u8;
        output[1..9].copy_from_slice(&self.size.to_le_bytes());
        output[9] = 1;
        output[10..].copy_from_slice(&self.digest);
        output
    }
    pub fn decode(bytes: &[u8]) -> Option<Self> {
        if bytes.len() != 42 || bytes[9] != 1 { return None; }
        Some(Self {
            kind: Kind::ALL.into_iter().find(|k| *k as u8 == bytes[0])?,
            size: u64::from_le_bytes(bytes[1..9].try_into().ok()?),
            digest: bytes[10..].try_into().ok()?,
        })
    }
}

impl fmt::Display for Ref {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{},{},b3:", self.kind.name(), self.size)?;
        for byte in self.digest { write!(f, "{byte:02x}")?; }
        Ok(())
    }
}

pub const MAX_ENTRIES: usize = 1 << 20;
pub const MAX_REFS: usize = 1 << 16;
pub const MAX_PAYLOAD: usize = 1 << 16;

pub fn max_size(kind: Kind) -> u64 {
    match kind {
        Kind::Blob => u64::MAX,
        Kind::Tree => (10 + MAX_ENTRIES as u64 * (1 + 255 + 1 + 2 + 4095)) as u64,
        Kind::Node => (14 + MAX_REFS * 42 + MAX_PAYLOAD) as u64,
    }
}

#[derive(Debug, Eq, PartialEq)]
pub struct Entry {
    pub name: Vec<u8>,
    pub value: EntryValue,
}

#[derive(Debug, Eq, PartialEq)]
pub enum EntryValue {
    File { executable: bool, reference: Ref },
    Directory(Ref),
    Symlink(Vec<u8>),
}

#[derive(Debug, Eq, PartialEq)]
pub enum Object {
    Blob(Vec<u8>),
    Tree(Vec<Entry>),
    Node { refs: Vec<Ref>, payload: Vec<u8> },
}

impl Object {
    pub fn kind(&self) -> Kind {
        match self { Self::Blob(_) => Kind::Blob, Self::Tree(_) => Kind::Tree, Self::Node { .. } => Kind::Node }
    }
    pub fn children(&self) -> Vec<Ref> {
        match self {
            Self::Blob(_) => vec![],
            Self::Tree(entries) => entries.iter().filter_map(|e| match e.value {
                EntryValue::File { reference, .. } | EntryValue::Directory(reference) => Some(reference),
                EntryValue::Symlink(_) => None,
            }).collect(),
            Self::Node { refs, .. } => refs.clone(),
        }
    }
}

pub fn name_valid(name: &[u8]) -> bool {
    (1..=255).contains(&name.len()) && !matches!(name, b"." | b"..")
        && !name.iter().any(|b| matches!(b, b'/' | 0))
}

pub fn target_valid(target: &[u8]) -> bool {
    (1..=4095).contains(&target.len()) && !target.contains(&0)
}

fn header(kind: Kind) -> [u8; 6] { [b'H', b'C', b'A', b'S', kind as u8, 1] }

pub fn encode(obj: &Object) -> Option<Vec<u8>> {
    let mut out = header(obj.kind()).to_vec();
    match obj {
        Object::Blob(bytes) => return Some(bytes.clone()),
        Object::Tree(entries) => {
            if entries.len() > MAX_ENTRIES { return None; }
            out.extend((entries.len() as u32).to_le_bytes());
            let mut last: &[u8] = b"";
            for entry in entries {
                if !name_valid(&entry.name) || entry.name.as_slice() <= last { return None; }
                last = &entry.name;
                out.push(last.len() as u8);
                out.extend(last);
                match &entry.value {
                    EntryValue::File { executable, reference } if reference.kind == Kind::Blob => {
                        out.push(u8::from(*executable));
                        out.extend(reference.encode());
                    }
                    EntryValue::Directory(reference) if reference.kind == Kind::Tree => {
                        out.push(2);
                        out.extend(reference.encode());
                    }
                    EntryValue::Symlink(target) if target_valid(target) => {
                        out.push(3);
                        out.extend((target.len() as u16).to_le_bytes());
                        out.extend(target);
                    }
                    _ => return None,
                }
            }
        }
        Object::Node { refs, payload } => {
            if refs.len() > MAX_REFS || payload.len() > MAX_PAYLOAD { return None; }
            out.extend((refs.len() as u32).to_le_bytes());
            for r in refs { out.extend(r.encode()); }
            out.extend((payload.len() as u32).to_le_bytes());
            out.extend(payload);
        }
    }
    Some(out)
}

fn take<'a>(input: &mut &'a [u8], n: usize) -> Option<&'a [u8]> {
    let (value, rest) = input.split_at_checked(n)?;
    *input = rest;
    Some(value)
}

pub fn decode(kind: Kind, bytes: &[u8]) -> Option<Object> {
    if kind == Kind::Blob { return Some(Object::Blob(bytes.to_vec())); }
    let mut input = bytes.strip_prefix(&header(kind)[..])?;
    let n = u32::from_le_bytes(take(&mut input, 4)?.try_into().ok()?) as usize;
    let object = match kind {
        Kind::Blob => unreachable!(),
        Kind::Tree => {
            if n > MAX_ENTRIES || n > input.len() / 6 { return None; }
            let mut entries = Vec::new();
            let mut last: &[u8] = b"";
            for _ in 0..n {
                let len = take(&mut input, 1)?[0] as usize;
                let name = take(&mut input, len)?;
                if !name_valid(name) || name <= last { return None; }
                last = name;
                let value = match take(&mut input, 1)?[0] {
                    x @ 0..=1 => {
                        let reference = Ref::decode(take(&mut input, 42)?)?;
                        if reference.kind != Kind::Blob { return None; }
                        EntryValue::File { executable: x == 1, reference }
                    }
                    2 => {
                        let r = Ref::decode(take(&mut input, 42)?)?;
                        if r.kind != Kind::Tree { return None; }
                        EntryValue::Directory(r)
                    }
                    3 => {
                        let len = u16::from_le_bytes(take(&mut input, 2)?.try_into().ok()?) as usize;
                        let target = take(&mut input, len)?;
                        if !target_valid(target) { return None; }
                        EntryValue::Symlink(target.to_vec())
                    }
                    _ => return None,
                };
                entries.push(Entry { name: name.to_vec(), value });
            }
            Object::Tree(entries)
        }
        Kind::Node => {
            if n > MAX_REFS || n > input.len() / 42 { return None; }
            let refs = (0..n).map(|_| Ref::decode(take(&mut input, 42)?)).collect::<Option<_>>()?;
            let len = u32::from_le_bytes(take(&mut input, 4)?.try_into().ok()?) as usize;
            if len > MAX_PAYLOAD { return None; }
            Object::Node { refs, payload: take(&mut input, len)?.to_vec() }
        }
    };
    input.is_empty().then_some(object)
}
