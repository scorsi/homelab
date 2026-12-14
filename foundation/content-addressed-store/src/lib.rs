mod blake3;
mod capi;
mod filesystem;
mod layout;
mod linux;
pub mod object;
mod store;
mod stream;
mod verify;

pub use blake3::{Digest, Hasher, hash};
pub use layout::Store;
pub use linux::regular;
pub use object::{Kind, Ref, hex};
pub use store::Error;
pub use stream::{hash_file, hash_stream};

#[cfg(test)]
#[path = "../tests/unit.rs"]
mod tests;
