use super::error::Result;
use super::linux::{directory, regular};
use super::publish::sync_dir;
use super::{Error, Ref};
use std::fs::{self, OpenOptions};
use std::io::{self, ErrorKind, Read, Write};
use std::path::{Path, PathBuf};

const LAYOUT: &[u8] = b"content-addressed-store layout 1\nalgorithm=b3\nencoding=none\n";
const INSTANCE_DIRS: [&str; 6] = ["tmp", "quarantine", "objects", "objects/blob", "objects/tree", "objects/node"];
pub(super) const HEADER: &[u8] = b"HOBJ\0";

fn instance_directory(path: &Path) -> io::Result<()> {
    directory(path).map(|_| ()).map_err(|e|
        io::Error::new(e.kind(), format!("store directory {}: {e}", path.display())))
}

pub(super) fn parent_of(path: &Path) -> &Path {
    path.parent().filter(|p| !p.as_os_str().is_empty()).unwrap_or(Path::new("."))
}

pub struct Store {
    pub(super) root: PathBuf,
    /// Only publication invokes this synchronously, before acknowledging repair.
    pub on_quarantine: Option<fn(Ref)>,
}

pub(super) struct Location {
    pub(super) kind: PathBuf,
    pub(super) shard: PathBuf,
    pub(super) path: PathBuf,
}

pub(super) fn classify(r: Ref, error: io::Error) -> Error {
    match error.kind() {
        ErrorKind::NotFound => Error::Missing(r),
        ErrorKind::InvalidData => Error::Corrupt(r),
        _ => error.into(),
    }
}

impl Store {
    pub fn create(path: &Path, version: u32, algorithm: &str, encoding: &str) -> Result<()> {
        if (version, algorithm, encoding) != (1, "b3", "none") {
            return Err(Error::Invalid("unsupported store configuration"));
        }
        fs::create_dir(path)?;
        for dir in INSTANCE_DIRS {
            fs::create_dir(path.join(dir))?;
        }
        sync_dir(&path.join("objects"))?;
        let mut layout = OpenOptions::new().create_new(true).write(true).open(path.join("layout"))?;
        layout.write_all(LAYOUT)?;
        layout.sync_all()?;
        sync_dir(path)?;
        sync_dir(parent_of(path))?;
        Ok(())
    }

    pub fn open(path: &Path) -> Result<Self> {
        directory(path)?;
        let mut bytes = Vec::new();
        regular(&path.join("layout"))?.take(LAYOUT.len() as u64 + 1).read_to_end(&mut bytes)?;
        if bytes != LAYOUT { return Err(Error::Invalid("unsupported store layout")); }
        for dir in INSTANCE_DIRS { instance_directory(&path.join(dir))?; }
        Ok(Self { root: fs::canonicalize(path)?, on_quarantine: None })
    }

    pub(super) fn locate(&self, r: Ref, create: bool) -> Result<Location> {
        let kind = self.root.join("objects").join(r.kind.name());
        // Unlike shards, kind directories are mandatory.
        instance_directory(&kind)?;
        let id = r.id();
        let shard = kind.join(&id[3..5]);
        if create {
            match fs::create_dir(&shard) {
                Ok(()) => {}
                Err(e) if e.kind() == ErrorKind::AlreadyExists => {}
                Err(e) => return Err(e.into()),
            }
        }
        directory(&shard).map_err(|e| classify(r, e))?;
        let path = shard.join(id);
        Ok(Location { kind, shard, path })
    }
}
