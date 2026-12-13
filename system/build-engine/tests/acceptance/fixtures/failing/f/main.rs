unsafe extern "C" {
    fn bad_value() -> u32;
}

fn main() {
    assert_eq!(unsafe { bad_value() }, 1);
}
