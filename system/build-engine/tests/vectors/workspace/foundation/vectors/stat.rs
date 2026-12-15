#[unsafe(no_mangle)]
pub extern "C" fn stat_value() -> u32 {
    vec_lib::value()
}
