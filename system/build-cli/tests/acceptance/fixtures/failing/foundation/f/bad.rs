#[unsafe(no_mangle)]
pub extern "C" fn bad_value() -> u32 {
    undefined_name
}
