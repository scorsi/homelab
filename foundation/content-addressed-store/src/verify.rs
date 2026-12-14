use super::error::{Error, Result};
use super::layout::{HEADER, Location, Store, classify};
use super::linux::{ELOOP, regular};
use super::object::{self, Kind, Object, Ref, hex};
use super::stream::pump;
use std::collections::{BTreeMap, BTreeSet};
use std::fs::{self, File};
use std::io::{self, ErrorKind, Read, Write};
use std::os::unix::{ffi::OsStrExt, fs::MetadataExt};

pub(super) fn inspect(mut file: &File, r: Ref, mut sink: impl Write) -> Result<Option<Object>> {
    if file.metadata()?.len().checked_sub(HEADER.len() as u64) != Some(r.size)
        || r.size > object::max_size(r.kind)
    { return Err(Error::Corrupt(r)); }
    let mut header = [0; HEADER.len()];
    if let Err(e) = file.read_exact(&mut header) {
        return Err(if e.kind() == ErrorKind::UnexpectedEof { Error::Corrupt(r) } else { e.into() });
    }
    if header != HEADER { return Err(Error::Corrupt(r)); }
    let mut structured = Vec::new();
    let (n, digest) = pump(file.take(r.size.saturating_add(1)), |bytes| {
        if r.kind != Kind::Blob {
            structured.try_reserve(bytes.len()).map_err(|_| Error::Memory)?;
            structured.extend_from_slice(bytes);
        }
        sink.write_all(bytes)?;
        Ok(())
    })?;
    if n != r.size || digest != r.digest { return Err(Error::Corrupt(r)); }
    if r.kind == Kind::Blob { return Ok(None); }
    object::decode(r.kind, &structured).map(Some).ok_or(Error::Corrupt(r))
}

fn invalid_reference_path(error: &Error) -> bool {
    matches!(error, Error::Missing(_) | Error::Corrupt(_))
        || matches!(error, Error::Io(e) if e.kind() == ErrorKind::NotADirectory || e.raw_os_error() == Some(ELOOP))
}

impl Store {
    pub(super) fn require(&self, r: Ref) -> Result<(Location, File)> {
        let loc = self.locate(r, false)?;
        let file = regular(&loc.path).map_err(|e| classify(r, e))?;
        inspect(&file, r, io::sink())?;
        Ok((loc, file))
    }

    pub fn contains(&self, r: Ref) -> Result<bool> {
        match self.require(r) {
            Ok(_) => Ok(true),
            Err(Error::Missing(_)) => Ok(false),
            Err(e) => Err(e),
        }
    }

    /// Bytes delivered to a writer before a failure must be discarded.
    pub fn read_stream(&self, r: Ref, writer: impl Write) -> Result<()> {
        let loc = self.locate(r, false)?;
        let f = regular(&loc.path).map_err(|e| classify(r, e))?;
        inspect(&f, r, writer)?;
        Ok(())
    }

    pub(super) fn structured(&self, r: Ref) -> Result<Object> {
        let loc = self.locate(r, false)?;
        let f = regular(&loc.path).map_err(|e| classify(r, e))?;
        inspect(&f, r, io::sink())?.ok_or(Error::Invalid("expected a structured object"))
    }

    pub fn read(&self, r: Ref) -> Result<Vec<u8>> {
        let mut bytes = Vec::new();
        self.read_stream(r, &mut bytes)?;
        Ok(bytes)
    }

    pub fn closure(&self, root: Ref) -> Result<Vec<Ref>> {
        let mut refs = vec![root];
        let mut sizes = BTreeMap::from([(root.digest, root.size)]);
        let mut seen = BTreeSet::from([root]);
        let mut i = 0;
        while let Some(&r) = refs.get(i) {
            i += 1;
            if r.kind == Kind::Blob { continue; }
            for child in self.structured(r)?.children() {
                let size = sizes.entry(child.digest).or_insert(child.size);
                if *size != child.size { return Err(Error::Invalid("conflicting sizes for an object ID")); }
                if seen.insert(child) { refs.push(child); }
            }
        }
        Ok(refs)
    }

    pub fn verify(&self, repair: bool, mut out: impl Write) -> Result<()> {
        let mut temporary = false;
        let mut bad = false;
        for file in fs::read_dir(self.root.join("tmp"))? {
            temporary = true;
            writeln!(out, "temporary: tmp/{}", file?.file_name().to_string_lossy())?;
        }
        let mut seen = BTreeSet::new();
        for kind_dir in fs::read_dir(self.root.join("objects"))? {
            let kind_dir = kind_dir?;
            let kname = kind_dir.file_name();
            let kind = kname.to_str().and_then(Kind::parse);
            let is_dir = kind_dir.file_type()?.is_dir();
            let Some(kind) = kind.filter(|_| is_dir) else {
                bad = true;
                writeln!(out, "invalid path: objects/{}", kname.to_string_lossy())?;
                continue;
            };
            seen.insert(kind);
            for shard in fs::read_dir(kind_dir.path())? {
                let shard = shard?;
                let shard_name = shard.file_name();
                let raw = shard_name.as_bytes();
                if raw.len() != 2 || !raw.iter().all(|&b| object::hex_byte(b).is_some()) || !shard.file_type()?.is_dir() {
                    bad = true;
                    writeln!(out, "invalid path: {}/{}", kind.name(), shard_name.to_string_lossy())?;
                    continue;
                }
                let mut quarantine = Vec::new();
                for entry in fs::read_dir(shard.path())? {
                    let entry = entry?;
                    let name = entry.file_name();
                    let digest = name.to_str().and_then(object::parse_id);
                    let is_file = entry.file_type()?.is_file();
                    let Some(digest) = digest.filter(|d| hex(&d[..1]).as_bytes() == raw && is_file) else {
                        bad = true;
                        writeln!(out, "invalid path: {}", entry.path().display())?;
                        continue;
                    };
                    let file = match regular(&entry.path()) {
                        Ok(f) => f,
                        Err(e) if e.kind() == ErrorKind::NotFound => continue, // Concurrent quarantine.
                        Err(e) => return Err(e.into()),
                    };
                    let stat = file.metadata()?;
                    let r = Ref { kind, size: stat.len().saturating_sub(HEADER.len() as u64), digest };
                    match inspect(&file, r, io::sink()) {
                        Ok(Some(object)) => for child in object.children() {
                            match self.require(child) {
                                Ok(_) => {}
                                // Missing shards and object files already become Error::Missing.
                                Err(Error::Io(e)) if e.kind() == ErrorKind::NotFound => {
                                    bad = true;
                                    writeln!(out, "missing directory: objects/{} (referenced by {r})", child.kind.name())?;
                                }
                                Err(e) if invalid_reference_path(&e) => {
                                    bad = true;
                                    writeln!(out, "{e} (referenced by {r})")?;
                                }
                                Err(e) => return Err(e),
                            }
                        },
                        Ok(None) => {}
                        Err(e @ Error::Corrupt(_)) => {
                            bad = true;
                            writeln!(out, "{e}")?;
                            if repair { quarantine.push((r, stat.ino(), entry.path())); }
                        }
                        Err(e) => return Err(e),
                    }
                }
                for (r, inode, path) in quarantine {
                    let loc = Location { kind: kind_dir.path(), shard: shard.path(), path };
                    if self.quarantine(&loc, r, inode, false)? { writeln!(out, "quarantined: {r}")?; }
                }
            }
        }
        for kind in Kind::ALL {
            if !seen.contains(&kind) {
                bad = true;
                writeln!(out, "missing directory: objects/{}", kind.name())?;
            }
        }
        if bad { Err(Error::Integrity) } else if temporary { Err(Error::Temporary) } else { Ok(()) }
    }
}
