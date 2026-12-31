#[test]
fn welcomes_the_named_project() {
    assert_eq!(rust_app::greeting("Example"), "Welcome to Example");
}
