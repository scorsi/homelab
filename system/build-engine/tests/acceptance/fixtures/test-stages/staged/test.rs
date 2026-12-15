use std::io::Write;

#[test]
fn read_runtime_data() {
    std::io::stderr().write_all(b"reading runtime data\n").unwrap();
    // Keep failure diagnostics independent of the test thread's OS ID.
    std::panic::set_hook(Box::new(|_| eprintln!("runtime input was not ready")));
    assert_eq!(std::fs::read_to_string("runtime.txt").unwrap(), "ready\n");
}
