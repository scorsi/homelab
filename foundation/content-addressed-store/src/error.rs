use super::object::Ref;
use std::{fmt, io};

#[derive(Debug)]
pub enum Error {
    Io(io::Error),
    Missing(Ref),
    Corrupt(Ref),
    Invalid(&'static str),
    Memory,
    Integrity,
    Temporary,
}

impl From<io::Error> for Error {
    fn from(e: io::Error) -> Self { Self::Io(e) }
}

impl fmt::Display for Error {
    fn fmt(&self, out: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Io(e) => write!(out, "{e}"),
            Self::Missing(r) => write!(out, "missing {r}"),
            Self::Corrupt(r) => write!(out, "corrupt {r}"),
            Self::Invalid(e) => out.write_str(e),
            Self::Memory => out.write_str("store allocation failed"),
            Self::Integrity => out.write_str("store integrity failure"),
            Self::Temporary => out.write_str("temporary leftovers"),
        }
    }
}

pub(super) type Result<T> = std::result::Result<T, Error>;
