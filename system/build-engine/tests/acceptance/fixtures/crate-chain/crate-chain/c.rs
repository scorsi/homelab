pub fn answer() -> u32 {
    b::value().0
}

#[test]
fn reaches_a_through_b() {
    assert_eq!(answer(), 42);
}
