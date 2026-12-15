unsafe extern "C" {
    fn lib_value() -> u32;
}

fn main() {
    assert_eq!(unsafe { lib_value() }, 42);
}
