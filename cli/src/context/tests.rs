use super::*;

#[test]
fn validates_names_and_reserved_commands() {
    assert!(context_key("team.home").is_ok());
    assert!(context_key("bad name").is_err());
    assert!(is_reserved_name("define"));
}
