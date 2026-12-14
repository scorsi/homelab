use super::digest::{Digest, Hasher};
use super::error::Result;
use super::linux::regular_without_links;
use super::{Error, Kind, Ref};
use std::io::{ErrorKind, Read};
use std::path::Path;

const BUF_SIZE: usize = 16 * 1024;

pub(super) fn pump(mut input: impl Read, mut consume: impl FnMut(&[u8]) -> Result<()>) -> Result<(u64, Digest)> {
    let mut buffer = [0; BUF_SIZE];
    let mut count = 0u64;
    let mut hash = Hasher::new();
    loop {
        let n = match input.read(&mut buffer) {
            Ok(0) => break,
            Ok(n) => n,
            Err(e) if e.kind() == ErrorKind::Interrupted => continue,
            Err(e) => return Err(e.into()),
        };
        count = count.checked_add(n as u64).ok_or(Error::Invalid("object size overflow"))?;
        consume(&buffer[..n])?;
        hash.update(&buffer[..n]);
    }
    Ok((count, hash.finish()))
}

pub fn hash_stream(input: impl Read) -> Result<Ref> {
    let (size, digest) = pump(input, |_| Ok(()))?;
    Ok(Ref { kind: Kind::Blob, size, digest })
}

pub fn hash_file(path: &Path) -> Result<Ref> {
    hash_stream(regular_without_links(path)?)
}
