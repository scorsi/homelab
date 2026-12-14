pub struct Value(pub u32);

#[cfg(all(feature = "x", special, mode = "fixture"))]
pub fn gated() -> Value {
    Value(42)
}
