extern crate content_addressed_store;

use content_addressed_store::{Error, Ref, Store};
use std::ffi::{OsStr, OsString};
use std::io::{self, Write};
use std::path::Path;
use std::process::ExitCode;

fn run(args: &[OsString], mut stdout: impl Write) -> Result<(), Error> {
    let usage = || Error::Invalid("usage: cas-test-tool hash-blob | create ROOT 1 b3 none | \
        put-blob ROOT FILE | import ROOT DIR | read ROOT REF | closure ROOT REF | \
        materialize ROOT REF DEST writable|readonly | verify ROOT check|quarantine");
    let text = |i: usize| args.get(i).and_then(|s| s.to_str()).ok_or_else(usage);
    let reference = || Ref::parse(text(2)?).ok_or(Error::Invalid("invalid reference"));
    let command = text(0)?;
    if command == "hash-blob" && args.len() == 1 {
        writeln!(stdout, "{}", content_addressed_store::hash_stream(io::stdin().lock())?.id())?;
        return Ok(());
    }
    let root = Path::new(args.get(1).ok_or_else(usage)?);
    if command == "create" && args.len() == 5 {
        return Store::create(root, text(2)?.parse().map_err(|_| usage())?, text(3)?, text(4)?);
    }
    let mut store = Store::open(root)?;
    store.on_quarantine = Some(|r| eprintln!("quarantined corrupt {}/{}", r.kind.name(), r.id()));
    let arg = |i: usize| -> &OsStr { &args[i] };
    match (command, args.len()) {
        ("put-blob", 3) => writeln!(stdout, "{}", store.put_file(Path::new(arg(2)))?)?,
        ("import", 3) => writeln!(stdout, "{}", store.import(Path::new(arg(2)))?)?,
        ("read", 3) => stdout.write_all(&store.read(reference()?)?)?,
        ("closure", 3) => for r in store.closure(reference()?)? { writeln!(stdout, "{r}")?; },
        ("materialize", 5) => store.materialize(reference()?, Path::new(arg(3)), match text(4)? {
            "writable" => true, "readonly" => false, _ => return Err(usage()),
        })?,
        ("verify", 3) => store.verify(match text(2)? {
            "quarantine" => true, "check" => false, _ => return Err(usage()),
        }, io::stderr().lock())?,
        _ => return Err(usage()),
    }
    stdout.flush()?;
    Ok(())
}

/// The whole program, but for where its arguments come from and its output goes: the test
/// `tests/process.rs` is this tool too, when it starts itself again.
pub fn tool(args: &[OsString], stdout: impl Write) -> ExitCode {
    match run(args, stdout) {
        Ok(()) => ExitCode::SUCCESS,
        Err(e) => {
            eprintln!("error: {e}");
            ExitCode::FAILURE
        }
    }
}

fn main() -> ExitCode {
    let args: Vec<_> = std::env::args_os().skip(1).collect();
    tool(&args, io::stdout().lock())
}
