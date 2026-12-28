fn greeting() -> &'static str {
    "Hello, Rust!"
}

fn main() {
    println!("{}", greeting());
}

#[test]
fn greets() {
    assert_eq!(greeting(), "Hello, Rust!");
}
