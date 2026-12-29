unsafe extern "C" {
    fn gen_value() -> u32;
}

fn main() {
    assert_eq!(unsafe { gen_value() }, 42);
}
