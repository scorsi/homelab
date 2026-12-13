mod blake3;
mod capi;
mod filesystem;
pub mod object;
mod store;

pub use blake3::{Digest, Hasher, hash};
pub use object::{Kind, Ref, hex};
pub use store::{Error, Store, hash_file, hash_stream, regular};

#[cfg(test)]
#[path = "../tests/unit.rs"]
mod tests;
