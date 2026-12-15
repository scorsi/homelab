unsafe extern "C" {
    fn peer_value() -> u32;
    fn native_value() -> u32;
}

fn main() {
    assert_eq!(unsafe { peer_value() + native_value() }, 42);
}
