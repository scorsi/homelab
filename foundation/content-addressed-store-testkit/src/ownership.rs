use content_addressed_store::{Ref, Store};
use std::env;
use std::fs::{self, File, Permissions};
use std::os::unix::fs::{MetadataExt, PermissionsExt, chown};
use std::path::Path;
use std::process::{Command, ExitCode};

const WORK: &str = "HLAB_CAS_OWNERSHIP_WORK";
const STORE: &str = "ownership";
const SOURCE: &str = "owner-source";

fn prepare() -> Result<Ref, String> {
    let store = Path::new(STORE);
    Store::create(store, 1, "b3", "none")
        .map_err(|error| format!("prepared: create a new store: {error}"))?;
    let source = Path::new(SOURCE);
    fs::create_dir(source).map_err(|error| format!("prepared: create owner-source: {error}"))?;
    let file = source.join("file");
    fs::write(&file, b"unchanged\n")
        .map_err(|error| format!("prepared: write owner-source/file: {error}"))?;
    fs::set_permissions(&file, Permissions::from_mode(0o644))
        .map_err(|error| format!("prepared: give owner-source/file mode 644: {error}"))?;
    Store::open(store)
        .map_err(|error| format!("prepared: open the new store: {error}"))?
        .import(source)
        .map_err(|error| format!("prepared: import owner-source to obtain the reference R: {error}"))
}

fn set_owner(step: &str, file: &Path, uid: u32, gid: u32) -> Result<(), String> {
    chown(file, Some(uid), Some(gid)).map_err(|error| {
        format!("{step}: give {} the owner and group {uid}:{gid}: {error}", file.display())
    })
}

fn probe() -> Result<(), String> {
    let file = Path::new("owner-probe");
    File::create_new(file).map_err(|error| format!("probe: create a file under unshare: {error}"))?;
    for (uid, gid) in [(1, 0), (0, 1), (0, 0)] {
        set_owner("probe", file, uid, gid)?;
    }
    Ok(())
}

fn check_owner(file: &Path, uid: u32, gid: u32, when: &str) -> Result<(), String> {
    let metadata = fs::metadata(file).map_err(|error| {
        format!("inside: {when}, read the expected owner, group and mode {uid}:{gid} 644: {error}")
    })?;
    let (actual_uid, actual_gid, actual_mode) =
        (metadata.uid(), metadata.gid(), metadata.mode() & 0o7777);
    if (actual_uid, actual_gid, actual_mode) != (uid, gid, 0o644) {
        return Err(format!(
            "inside: {when}, expected {uid}:{gid} with mode 644; got {actual_uid}:{actual_gid} {actual_mode:o}"
        ));
    }
    Ok(())
}

fn inside(reference: Ref) -> Result<(), String> {
    let source = Path::new(SOURCE);
    let file = source.join("file");
    check_owner(&file, 0, 0, "before any change")?;
    let store = Store::open(Path::new(STORE))
        .map_err(|error| format!("inside: open the same store: {error}"))?;
    for (uid, gid) in [(1, 0), (0, 1)] {
        set_owner("inside", &file, uid, gid)?;
        check_owner(&file, uid, gid, "after the change")?;
        let actual = store.import(source).map_err(|error| {
            format!("inside: import with owner and group {uid}:{gid} gives R: {error}")
        })?;
        if actual != reference {
            return Err(format!(
                "inside: import with owner and group {uid}:{gid} gives R; expected {reference}, got {actual}"
            ));
        }
    }
    set_owner("inside", &file, 0, 0)?;
    check_owner(&file, 0, 0, "after giving back the original owner and group")
}

fn run_in_namespace(work: &str) -> Result<(), String> {
    let executable = env::current_exe().map_err(|error| format!("find this executable: {error}"))?;
    let output = Command::new("unshare")
        .args(["--user", "--map-auto", "--map-root-user", "--"])
        .arg(executable)
        .env(WORK, work)
        .output()
        .map_err(|error| format!("start unshare: {error}"))?;
    if output.status.success() {
        Ok(())
    } else {
        Err(format!(
            "{}\nstdout:\n{}\nstderr:\n{}",
            output.status,
            String::from_utf8_lossy(&output.stdout),
            String::from_utf8_lossy(&output.stderr),
        ))
    }
}

fn run() -> Result<(), String> {
    match env::var(WORK) {
        Ok(work) if work == "probe" => probe(),
        Ok(work) => {
            let reference = work.strip_prefix("inside ").and_then(Ref::parse)
                .ok_or("inside: the parent must give the reference R")?;
            inside(reference)
        }
        Err(env::VarError::NotPresent) => {
            let reference = prepare()?;
            run_in_namespace("probe").map_err(|diagnostic| {
                format!("probe: this host cannot give a process a second owner: {diagnostic}")
            })?;
            run_in_namespace(&format!("inside {reference}")).map_err(|diagnostic| {
                format!("outside: the executable under unshare did not exit with status 0: {diagnostic}")
            })?;
            println!("PASS import ignores owner and group");
            Ok(())
        }
        Err(error) => Err(format!("outside: read the work for the executable under unshare: {error}")),
    }
}

fn main() -> ExitCode {
    match run() {
        Ok(()) => ExitCode::SUCCESS,
        Err(diagnostic) => {
            eprintln!("{diagnostic}");
            ExitCode::FAILURE
        }
    }
}
