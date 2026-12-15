use std::env;
use std::ffi::c_void;
use std::fs::{File, OpenOptions};
use std::io;
use std::os::fd::AsRawFd;
use std::path::Path;
use std::thread::sleep;
use std::time::{Duration, Instant};

unsafe extern "C" {
    fn mmap(addr: *mut c_void, len: usize, prot: i32, flags: i32, fd: i32, offset: i64)
        -> *mut c_void;
    fn munmap(addr: *mut c_void, len: usize) -> i32;
}

fn wait(path: &str) {
    let deadline = Instant::now() + Duration::from_secs(60);
    while !Path::new(path).exists() {
        assert!(Instant::now() < deadline, "timed out waiting for {path}");
        sleep(Duration::from_millis(20));
    }
}

fn main() -> io::Result<()> {
    let args: Vec<_> = env::args().skip(1).collect();
    let [path, mapped, ready, release, done] = args.as_slice() else {
        panic!("usage: mmap-write FILE MAPPED READY RELEASE DONE");
    };
    let file = OpenOptions::new().read(true).write(true).open(path)?;
    let len = file.metadata()?.len() as usize;
    // Linux x86_64: PROT_READ | PROT_WRITE, MAP_SHARED.
    let addr = unsafe { mmap(std::ptr::null_mut(), len, 3, 1, file.as_raw_fd(), 0) };
    if addr as isize == -1 {
        return Err(io::Error::last_os_error());
    }
    let byte = (0..len)
        .map(|offset| unsafe { addr.cast::<u8>().add(offset) })
        .find(|byte| unsafe { byte.read_volatile() } == b'O')
        .expect("missing fixture byte O");
    File::create(mapped)?;
    wait(ready);
    unsafe { byte.write_volatile(b'N') };
    File::create(release)?;
    // Closing a writable fd would notify inotify, even though mmap writes
    // do not. Keep both the mapping and fd open until the build has exited.
    wait(done);
    if unsafe { munmap(addr, len) } != 0 {
        return Err(io::Error::last_os_error());
    }
    Ok(())
}
