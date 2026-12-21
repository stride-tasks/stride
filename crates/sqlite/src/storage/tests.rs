use super::*;

#[test]
fn key_validation() {
    for key in ["a", "app.dark-mode", "plugin.my_plugin.key1"] {
        assert!(parse_key(key).is_ok(), "{key}");
    }
    for key in ["", ".", "a.", ".a", "a..b", "a:b", "a b", "a/b", "é.a"] {
        assert!(parse_key(key).is_err(), "{key}");
    }
}

#[test]
fn set_get_list_remove() -> Result<()> {
    let mut db = StorageDatabase::open_in_memory()?;
    let transaction = db.transaction()?;
    let storage = StorageTransaction::new(transaction);

    let int = ConfigValue::Integer { value: -5 };
    let boolean = ConfigValue::Boolean { value: true };
    storage.set("app.b", &boolean)?;
    storage.set("app.a", &ConfigValue::string("x"))?;
    storage.set("app.a", &int)?;

    let items = storage.get(&["app.*"])?;
    assert_eq!(
        items,
        vec![
            StorageItem {
                key: "app.a".into(),
                value: int.clone()
            },
            StorageItem {
                key: "app.b".into(),
                value: boolean
            },
        ]
    );

    let items = storage.get(&["app.a", "app.missing"])?;
    assert_eq!(items.len(), 1);
    assert_eq!(items[0].value, int);

    let removed = storage.remove(&["app.a", "app.missing"])?;
    assert_eq!(removed, vec!["app.a".into()]);
    assert_eq!(storage.get(&["app.*"])?.len(), 1);

    assert!(storage.set("bad key", &int).is_err());
    Ok(())
}

#[test]
fn get_and_list_only_recurse_for_wildcard_queries() -> Result<()> {
    let mut db = StorageDatabase::open_in_memory()?;
    let storage = StorageTransaction::new(db.transaction()?);
    let value = ConfigValue::Integer { value: 1 };
    storage.set("x", &value)?;
    storage.set("x.y", &value)?;
    storage.set("x.y.z", &value)?;
    storage.set("xy", &value)?;
    storage.set("y", &value)?;

    let items = storage.get(&["x"])?;
    assert_eq!(
        items
            .iter()
            .map(|item| item.key.as_ref())
            .collect::<Vec<_>>(),
        vec!["x"]
    );

    let items = storage.get(&["x.*"])?;
    assert_eq!(
        items
            .iter()
            .map(|item| item.key.as_ref())
            .collect::<Vec<_>>(),
        vec!["x.y", "x.y.z"]
    );

    let items = storage.list_matching("x.y")?;
    assert_eq!(
        items
            .iter()
            .map(|item| item.key.as_ref())
            .collect::<Vec<_>>(),
        vec!["x.y"]
    );

    let items = storage.list_matching("x.*")?;
    assert_eq!(
        items
            .iter()
            .map(|item| item.key.as_ref())
            .collect::<Vec<_>>(),
        vec!["x.y", "x.y.z"]
    );

    assert!(storage.list_matching("x..y").is_err());
    assert!(storage.list_matching("x.*.y").is_err());
    Ok(())
}

#[test]
fn migration_merges_legacy_groups_into_keys() -> Result<()> {
    let mut connection = Connection::open_in_memory()?;
    apply_migrations(&mut connection, &[&StorageMigration])?;
    connection.execute(
        "INSERT INTO storage_namespace_table (name) VALUES ('context')",
        (),
    )?;
    let value = ConfigValue::Integer { value: 1 };
    connection.execute(
        indoc! {"
            INSERT INTO storage_item_table (namespace_id, key, type, value)
            VALUES (1, 'work', ?1, ?2)
        "},
        (value.as_type_name(), value.as_value_boxed_slice()),
    )?;

    apply_migrations(&mut connection, &[&StorageMigration, &StorageKeyMigration])?;
    let storage = StorageTransaction::new(connection.transaction()?);
    let items = storage.get(&["context.*"])?;
    assert_eq!(items.len(), 1);
    assert_eq!(items[0].key.as_ref(), "context.work");
    Ok(())
}
