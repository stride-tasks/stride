use indoc::indoc;
use rusqlite::{Connection, Transaction};
use stride_api::{ConfigValue, StorageItem};

use std::{collections::BTreeMap, path::Path};

use crate::{Error, Migration, Result, apply_migrations};

#[cfg(test)]
mod tests;

const SQL: &str = r"
CREATE TABLE storage_namespace_table (
    `id` INTEGER NOT NULL PRIMARY KEY,
    `name` TEXT NOT NULL UNIQUE CHECK (length(`name`) != 0)
) STRICT;

CREATE TABLE storage_item_table (
    `namespace_id` INTEGER NOT NULL,
    `key` TEXT NOT NULL CHECK (length(`key`) != 0),
    `type` TEXT NOT NULL,
    `value` BLOB NOT NULL,

    PRIMARY KEY (`namespace_id`, `key`),
    FOREIGN KEY (`namespace_id`) REFERENCES storage_namespace_table(`id`) ON DELETE CASCADE
) WITHOUT ROWID, STRICT;

";

/// Creates the legacy storage tables.
///
/// Add it and [`StorageKeyMigration`] to the migration list of any database that should have
/// key-value storage.
#[derive(Debug, Clone, Copy)]
pub struct StorageMigration;

impl Migration for StorageMigration {
    fn sql(&self) -> &str {
        SQL
    }
}

const MERGE_KEY_SQL: &str = r"
ALTER TABLE storage_item_table RENAME TO storage_item_table_with_namespace;

CREATE TABLE storage_item_table (
    `key` TEXT NOT NULL PRIMARY KEY CHECK (length(`key`) != 0),
    `type` TEXT NOT NULL,
    `value` BLOB NOT NULL
) WITHOUT ROWID, STRICT;

INSERT INTO storage_item_table (`key`, `type`, `value`)
SELECT n.name || '.' || i.key, i.type, i.value
FROM storage_item_table_with_namespace i
JOIN storage_namespace_table n ON n.id = i.namespace_id;

DROP TABLE storage_item_table_with_namespace;
DROP TABLE storage_namespace_table;
";

/// Merges storage groups and keys into dotted hierarchical keys.
#[derive(Debug, Clone, Copy)]
pub struct StorageKeyMigration;

impl Migration for StorageKeyMigration {
    fn sql(&self) -> &str {
        MERGE_KEY_SQL
    }
}

fn is_valid_name(name: &str) -> bool {
    !name.is_empty()
        && name
            .bytes()
            .all(|byte| byte.is_ascii_alphanumeric() || byte == b'-' || byte == b'_')
}

/// Validates and returns a dotted storage key.
///
/// Each part is a non-empty name made of ASCII alphanumerics, '-' or '_'.
pub fn parse_key(key: &str) -> Result<&str> {
    key.split('.')
        .all(is_valid_name)
        .then_some(key)
        .ok_or_else(|| Error::InvalidKey { key: key.into() })
}

#[derive(Debug, Clone, Copy)]
struct StorageQuery<'a> {
    key: &'a str,
    recursive: bool,
}

impl<'a> StorageQuery<'a> {
    fn parse(query: &'a str) -> Result<Self> {
        let (key, recursive) = match query.strip_suffix(".*") {
            Some(key) => (key, true),
            None => (query, false),
        };
        Ok(Self {
            key: parse_key(key)?,
            recursive,
        })
    }
}

/// Key-value storage over a connection to a database that applied [`StorageMigration`].
#[derive(Debug)]
pub struct StorageTransaction<'a> {
    transaction: Transaction<'a>,
}

impl<'a> StorageTransaction<'a> {
    #[must_use]
    pub fn new(transaction: Transaction<'a>) -> Self {
        Self { transaction }
    }

    /// Lists items matching an exact key or a recursive `key.*` query, ordered by key.
    pub fn list_matching(&self, query: &str) -> Result<Vec<StorageItem>> {
        self.items_matching(StorageQuery::parse(query)?)
    }

    /// Gets items matching the given exact keys or recursive `key.*` queries.
    pub fn get<K: AsRef<str>>(&self, queries: &[K]) -> Result<Vec<StorageItem>> {
        let queries = queries
            .iter()
            .map(|query| StorageQuery::parse(query.as_ref()))
            .collect::<Result<Vec<_>>>()?;
        let mut items = BTreeMap::new();

        for query in queries {
            for item in self.items_matching(query)? {
                items.entry(item.key.clone()).or_insert(item);
            }
        }

        Ok(items.into_values().collect())
    }

    fn items_matching(&self, query: StorageQuery<'_>) -> Result<Vec<StorageItem>> {
        if query.recursive {
            let lower_bound = format!("{}.", query.key);
            let upper_bound = format!("{}/", query.key);
            let mut sql = self.transaction.prepare_cached(indoc! {"
                SELECT key, type, value
                FROM storage_item_table
                WHERE key >= ?1 AND key < ?2
                ORDER BY key
            "})?;
            let rows = sql.query_map((&lower_bound, &upper_bound), Self::row_to_item)?;
            return rows.map(|row| row?).collect();
        }

        let mut sql = self.transaction.prepare_cached(indoc! {"
            SELECT key, type, value
            FROM storage_item_table
            WHERE key = ?1
        "})?;
        let rows = sql.query_map([query.key], Self::row_to_item)?;
        rows.map(|row| row?).collect()
    }

    /// Adds the key, or changes its value if it already exists.
    pub fn set(&self, key: &str, value: &ConfigValue) -> Result<()> {
        let key = parse_key(key)?;
        let mut sql = self.transaction.prepare_cached(indoc! {"
            INSERT INTO storage_item_table (key, type, value)
            VALUES (?1, ?2, ?3)
            ON CONFLICT (key) DO UPDATE SET type = excluded.type, value = excluded.value
        "})?;
        sql.execute((key, value.as_type_name(), value.as_value_boxed_slice()))?;
        Ok(())
    }

    /// Removes the given keys atomically, returns the keys that were actually removed.
    pub fn remove<K: AsRef<str>>(&self, keys: &[K]) -> Result<Vec<Box<str>>> {
        let keys = keys
            .iter()
            .map(|key| parse_key(key.as_ref()))
            .collect::<Result<Vec<_>>>()?;

        let mut removed = Vec::new();
        let mut sql = self.transaction.prepare_cached(indoc! {"
            DELETE FROM storage_item_table
            WHERE key = ?1
        "})?;
        for key in keys {
            if sql.execute([key])? != 0 {
                removed.push(key.into());
            }
        }
        Ok(removed)
    }

    fn row_to_item(row: &rusqlite::Row<'_>) -> rusqlite::Result<Result<StorageItem>> {
        let key = row.get::<_, Box<str>>("key")?;
        let type_name = row.get::<_, Box<str>>("type")?;
        let bytes = row.get::<_, Vec<u8>>("value")?;

        Ok(ConfigValue::from_type_name_and_bytes(&type_name, &bytes)
            .map(|value| StorageItem {
                key: key.clone(),
                value,
            })
            .map_err(|source| Error::InvalidValue { key, source }))
    }

    pub fn commit(self) -> Result<()> {
        self.transaction.commit()?;
        Ok(())
    }
}

/// A standalone sqlite database that only contains the key-value storage.
///
/// Used for storage that isn't owned by a more specific database, like the global storage.
#[derive(Debug)]
pub struct StorageDatabase {
    connection: Connection,
}

impl StorageDatabase {
    /// Opens (creating it if needed) the database at the given path and applies migrations.
    pub fn open(path: &Path) -> Result<Self> {
        Self::init(Connection::open(path)?)
    }

    pub fn open_in_memory() -> Result<Self> {
        Self::init(Connection::open_in_memory()?)
    }

    fn init(mut connection: Connection) -> Result<Self> {
        apply_migrations(&mut connection, &[&StorageMigration, &StorageKeyMigration])?;
        Ok(Self { connection })
    }

    pub fn transaction(&mut self) -> Result<Transaction<'_>> {
        Ok(self.connection.transaction()?)
    }
}
