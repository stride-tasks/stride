#[cfg(test)]
mod tests;

use chrono::{DateTime, Utc};
use indoc::indoc;
use rusqlite::{Connection, OptionalExtension, Row, functions::FunctionFlags, types::Value};
use stride_api::{
    BackendInstance, BackendInstanceState, Config, ConfigField, ConfigValue, Task, TaskAnnotation,
    TaskPriority, TaskQuery, TaskQueryTerm, TaskStatus, TaskUda,
};
use stride_crdt::{actor::ActorId, hlc::Clock};
use uuid::Uuid;

use std::{collections::HashSet, path::Path, rc::Rc};

use crate::{
    Result, Sql, apply_migrations, conversion::task_priority_to_sql,
    database::transaction::TaskTransaction, task_status_to_sql,
};

pub(crate) mod transaction;

const SQL_ALL: &str = r"
WITH task_depends_cte AS (
    SELECT
        parent_task_id AS id,
        stride_blob_concat(child_task_id) AS depends
    FROM
        task_dependency_table
    GROUP BY
        parent_task_id
),
task_tags_cte AS (
    SELECT
        task_id,
        string_agg(tag_id, char(0)) AS tags
    FROM
        task_tag_table
    GROUP BY
        task_id
),
task_annotations_cte AS (
    SELECT
        task_id,
        stride_blob_concat(id) AS ids,
        string_agg(entry, ' ') AS entries,
        string_agg(text, char(0)) AS texts
    FROM
        annotation_table
    WHERE
        tombstone = 0
    GROUP BY
        task_id
),
task_udas_cte AS (
    SELECT
        task_id,
        string_agg(key, char(0)) AS keys,
        string_agg(value, char(0)) AS values_
    FROM
        uda_table
    GROUP BY
        task_id
)

SELECT
    task.id,
    task.title,
    task.entry,
    task.status,
    task.priority,
    task.project,
    task.modified,
    task.due,
    task.wait,
    depends_cte.depends,
    annotations_cte.ids AS annotation_ids,
    annotations_cte.entries AS annotation_entries,
    annotations_cte.texts AS annotation_texts,
    udas_cte.keys AS uda_keys,
    udas_cte.values_ AS uda_values,
    tags_cte.tags
FROM
    task_table task
LEFT JOIN
    task_depends_cte depends_cte ON depends_cte.id = task.id
LEFT JOIN
    task_tags_cte tags_cte ON tags_cte.task_id = task.id
LEFT JOIN
    task_annotations_cte annotations_cte ON annotations_cte.task_id = task.id
LEFT JOIN
    task_udas_cte udas_cte ON udas_cte.task_id = task.id
WHERE
    task.tombstone = 0
    AND task.status IN rarray(?1)
";

fn task_query_term_to_sql(term: &TaskQueryTerm, parameters: &mut Vec<Value>) -> String {
    let bind = |parameters: &mut Vec<Value>, value: Value| {
        parameters.push(value);
        format!("?{}", parameters.len() + 1)
    };

    match term {
        TaskQueryTerm::Tag { tag } => {
            let tag = bind(parameters, Value::Text(tag.to_string()));
            format!(
                "EXISTS (SELECT 1 FROM task_tag_table task_tag WHERE task_tag.task_id = task.id AND task_tag.tag_id = {tag})"
            )
        }
        TaskQueryTerm::Project { project } => {
            let project = bind(parameters, Value::Text(project.to_string()));
            format!(
                "COALESCE(lower(task.project) = lower({project}) OR substr(lower(task.project), 1, length({project}) + 1) = lower({project}) || '.', 0)"
            )
        }
        TaskQueryTerm::Priority { priority } => {
            let priority = bind(parameters, Value::Integer(task_priority_to_sql(*priority)));
            format!("COALESCE(task.priority = {priority}, 0)")
        }
        TaskQueryTerm::Status { status } => {
            let status = bind(parameters, Value::Integer(task_status_to_sql(*status)));
            format!("COALESCE(task.status = {status}, 0)")
        }
        TaskQueryTerm::Due { due } => {
            if *due {
                "task.due IS NOT NULL".into()
            } else {
                "task.due IS NULL".into()
            }
        }
        TaskQueryTerm::Text { text } => {
            let text = bind(parameters, Value::Text(text.to_string()));
            format!("COALESCE(instr(lower(task.title), lower({text})) > 0, 0)")
        }
        TaskQueryTerm::And { terms } => combine_task_query_terms(terms, "AND", "1", parameters),
        TaskQueryTerm::Or { terms } => combine_task_query_terms(terms, "OR", "0", parameters),
        TaskQueryTerm::Not { terms } => format!(
            "NOT ({})",
            combine_task_query_terms(terms, "AND", "1", parameters)
        ),
    }
}

fn combine_task_query_terms(
    terms: &[TaskQueryTerm],
    operator: &str,
    empty: &str,
    parameters: &mut Vec<Value>,
) -> String {
    if terms.is_empty() {
        return empty.into();
    }
    terms
        .iter()
        .map(|term| format!("({})", task_query_term_to_sql(term, parameters)))
        .collect::<Vec<_>>()
        .join(&format!(" {operator} "))
}

const SQL_BY_ID: &str = r"
WITH task_depends_cte AS (
    SELECT
        parent_task_id AS id,
        stride_blob_concat(child_task_id) AS depends
    FROM
        task_dependency_table
    GROUP BY
        parent_task_id
),
task_tags_cte AS (
    SELECT
        task_id,
        string_agg(tag_id, char(0)) AS tags
    FROM
        task_tag_table
    GROUP BY
        task_id
),
task_annotations_cte AS (
    SELECT
        task_id,
        stride_blob_concat(id) AS ids,
        string_agg(entry, ' ') AS entries,
        string_agg(text, char(0)) AS texts
    FROM
        annotation_table
    WHERE
        tombstone = 0
    GROUP BY
        task_id
),
task_udas_cte AS (
    SELECT
        task_id,
        string_agg(key, char(0)) AS keys,
        string_agg(value, char(0)) AS values_
    FROM
        uda_table
    GROUP BY
        task_id
)

SELECT
    task.id,
    task.title,
    task.entry,
    task.status,
    task.priority,
    task.project,
    task.modified,
    task.due,
    task.wait,
    depends_cte.depends,
    annotations_cte.ids AS annotation_ids,
    annotations_cte.entries AS annotation_entries,
    annotations_cte.texts AS annotation_texts,
    udas_cte.keys AS uda_keys,
    udas_cte.values_ AS uda_values,
    tags_cte.tags
FROM
    task_table task
LEFT JOIN
    task_depends_cte depends_cte ON depends_cte.id = task.id
LEFT JOIN
    task_tags_cte tags_cte ON tags_cte.task_id = task.id
LEFT JOIN
    task_annotations_cte annotations_cte ON annotations_cte.task_id = task.id
LEFT JOIN
    task_udas_cte udas_cte ON udas_cte.task_id = task.id
WHERE
    task.id = ?1
    AND task.tombstone = 0
";

#[derive(Debug)]
pub struct Database {
    actor_id: ActorId,
    pub clock: Clock,
    pub(crate) connection: Connection,
}

impl Database {
    #[inline]
    pub fn open(path: &Path, actor_id: ActorId, clock: Clock) -> Result<Self> {
        let connection = Connection::open(path)?;
        Self::init(connection, actor_id, clock)
    }

    #[inline]
    pub fn open_in_memory(actor_id: ActorId, clock: Clock) -> Result<Self> {
        let connection = Connection::open_in_memory()?;
        Self::init(connection, actor_id, clock)
    }

    #[inline]
    fn init(connection: Connection, actor_id: ActorId, clock: Clock) -> Result<Self> {
        struct BlobConcat;
        impl rusqlite::functions::Aggregate<Vec<u8>, Vec<u8>> for BlobConcat {
            fn init(&self, _: &mut rusqlite::functions::Context<'_>) -> rusqlite::Result<Vec<u8>> {
                Ok(Vec::new())
            }
            fn step(
                &self,
                ctx: &mut rusqlite::functions::Context<'_>,
                acc: &mut Vec<u8>,
            ) -> rusqlite::Result<()> {
                let arg = ctx.get::<Vec<u8>>(0)?;
                acc.extend_from_slice(&arg);
                Ok(())
            }
            fn finalize(
                &self,
                _: &mut rusqlite::functions::Context<'_>,
                acc: Option<Vec<u8>>,
            ) -> rusqlite::Result<Vec<u8>> {
                Ok(acc.unwrap_or_default())
            }
        }
        connection.create_aggregate_function(
            "stride_blob_concat",
            1,
            FunctionFlags::SQLITE_DETERMINISTIC,
            BlobConcat,
        )?;
        rusqlite::vtab::array::load_module(&connection)?;
        Ok(Self {
            actor_id,
            clock,
            connection,
        })
    }

    pub fn actor_id(&self) -> ActorId {
        self.actor_id
    }

    pub fn transaction(&mut self) -> Result<rusqlite::Transaction<'_>> {
        Ok(self.connection.transaction()?)
    }

    pub fn task_transaction(&mut self) -> Result<TaskTransaction<'_>> {
        TaskTransaction::new(self)
    }

    #[inline]
    pub fn apply_migrations(&mut self) -> Result<()> {
        apply_migrations(self)?;
        Ok(())
    }

    fn row_to_task(row: &Row<'_>) -> Result<Task, rusqlite::Error> {
        let id = row.get::<_, Uuid>("id")?;
        let title = row.get::<_, Option<Box<str>>>("title")?;
        let entry = row.get::<_, Sql<Option<DateTime<Utc>>>>("entry")?.value;
        let status = row.get::<_, Sql<Option<TaskStatus>>>("status")?.value;
        let priority = row.get::<_, Sql<Option<TaskPriority>>>("priority")?.value;
        let project = row.get::<_, Option<Box<str>>>("project")?;
        let modified = row.get::<_, Sql<Option<DateTime<Utc>>>>("modified")?.value;
        let due = row.get::<_, Sql<Option<DateTime<Utc>>>>("due")?.value;
        let wait = row.get::<_, Sql<Option<DateTime<Utc>>>>("wait")?.value;
        let depends = row
            .get::<_, Option<Vec<u8>>>("depends")?
            .map_or_default(|depends| {
                depends
                    .as_chunks::<16>()
                    .0
                    .iter()
                    .map(|bytes| Uuid::from_bytes(*bytes))
                    .collect()
            });
        let annoation_ids = row.get::<_, Option<Vec<u8>>>("annotation_ids")?;
        let annoation_entries = row.get::<_, Option<Box<str>>>("annotation_entries")?;
        let annoation_texts = row.get::<_, Option<Box<str>>>("annotation_texts")?;
        let uda_keys = row.get::<_, Option<Box<str>>>("uda_keys")?;
        let uda_values = row.get::<_, Option<Box<str>>>("uda_values")?;
        let tags = row
            .get::<_, Option<String>>("tags")?
            .map_or_default(|tags| tags.split('\0').map(Box::<str>::from).collect::<Vec<_>>());

        let mut annotations = Vec::new();
        if let (Some(ids), Some(entries), Some(text)) =
            (annoation_ids, annoation_entries, annoation_texts)
        {
            for (id, (entry, description)) in ids
                .as_chunks::<16>()
                .0
                .iter()
                .zip(entries.split(' ').zip(text.split('\0')))
            {
                let id = Uuid::from_bytes(*id);
                let entry = entry.parse::<i64>().expect("should be a valid integer");
                annotations.push(TaskAnnotation {
                    id,
                    entry: DateTime::from_timestamp_millis(entry)
                        .expect("should be a valid entry timestamp"),
                    text: description.into(),
                });
            }
        }

        let mut udas = Vec::new();
        if let (Some(keys), Some(values)) = (uda_keys, uda_values) {
            for (key, value) in keys.split('\0').zip(values.split('\0')) {
                udas.push(TaskUda {
                    key: key.into(),
                    value: value.into(),
                });
            }
        }

        Ok(Task {
            id,
            entry,
            status,
            title,
            modified,
            due,
            project,
            tags,
            annotations,
            priority,
            wait,
            depends,
            udas,
        })
    }

    pub fn all_tasks(&mut self) -> Result<Vec<Task>> {
        let mut tasks = self.tasks_by_status(
            &[TaskStatus::Pending, TaskStatus::Done, TaskStatus::Deleted].into(),
        )?;
        tasks.sort_unstable_by(|a, b| b.urgency().total_cmp(&a.urgency()));
        Ok(tasks)
    }

    pub fn task_query(&mut self, query: &TaskQuery) -> Result<Vec<Task>> {
        match query {
            TaskQuery::Id { id } => {
                let Some(tasks) = self.task_by_id(*id).transpose() else {
                    return Ok(Vec::new());
                };
                Ok(vec![tasks?])
            }
            TaskQuery::Title {
                title,
                statuses,
                limit,
            } => {
                // TODO: Optimize this by using sql directly.
                let statuses: HashSet<TaskStatus> = statuses.iter().copied().collect();
                let title = title.to_lowercase();
                let mut tasks = self.tasks_by_status(&statuses)?;
                tasks.retain(|task| {
                    task.title
                        .as_deref()
                        .is_some_and(|task_title| task_title.to_lowercase() == title)
                });
                tasks.sort_unstable_by(|a, b| b.urgency().total_cmp(&a.urgency()));
                tasks.truncate(limit.unwrap_or(usize::MAX));
                Ok(tasks)
            }
            TaskQuery::Filter {
                terms,
                statuses,
                limit,
            } => {
                let statuses = Rc::new(
                    statuses
                        .iter()
                        .copied()
                        .map(task_status_to_sql)
                        .map(Value::from)
                        .collect::<Vec<_>>(),
                );
                let mut parameters = Vec::new();
                let predicate = combine_task_query_terms(terms, "AND", "1", &mut parameters);
                let query = format!("{SQL_ALL} AND {predicate}");
                let mut statement = self.connection.prepare(&query)?;
                statement.raw_bind_parameter(1, statuses)?;
                for (index, parameter) in parameters.iter().enumerate() {
                    statement.raw_bind_parameter(index + 2, parameter)?;
                }

                let mut tasks = Vec::new();
                let mut rows = statement.raw_query();
                while let Some(row) = rows.next()? {
                    tasks.push(Self::row_to_task(row)?);
                }
                tasks.sort_unstable_by(|a, b| b.urgency().total_cmp(&a.urgency()));
                tasks.truncate(limit.unwrap_or(usize::MAX));
                Ok(tasks)
            }
        }
    }

    pub fn tasks_by_status(&mut self, status: &HashSet<TaskStatus>) -> Result<Vec<Task>> {
        let mut tasks = Vec::new();
        let mut sql = self.connection.prepare_cached(SQL_ALL)?;
        let statys_array = Rc::new(
            status
                .iter()
                .copied()
                .map(task_status_to_sql)
                .map(Value::from)
                .collect::<Vec<_>>(),
        );
        let task_iter = sql.query_map([statys_array], Self::row_to_task)?;
        for task in task_iter {
            let task = task?;
            if let Some(task_status) = &task.status
                && status.contains(task_status)
            {
                tasks.push(task);
            }
        }
        Ok(tasks)
    }

    pub fn tasks_by_title(&mut self, title: &str) -> Result<Vec<Task>> {
        let title = title.to_lowercase();
        let mut tasks = Vec::new();
        let mut sql = self.connection.prepare_cached(SQL_ALL)?;
        let task_iter = sql.query_map([], Self::row_to_task)?;
        for task in task_iter {
            let task = task?;
            if task
                .title
                .as_ref()
                .is_some_and(|task_title| task_title.to_lowercase() == title)
            {
                tasks.push(task);
            }
        }
        tasks.sort_unstable_by(|a, b| b.urgency().total_cmp(&a.urgency()));
        Ok(tasks)
    }

    pub fn task_by_id(&mut self, id: Uuid) -> Result<Option<Task>> {
        self.connection
            .query_row(SQL_BY_ID, (id,), Self::row_to_task)
            .optional()
            .map_err(Into::into)
    }

    pub fn add_backend(&mut self, backend: &BackendInstance) -> Result<()> {
        let transaction = self.connection.transaction()?;

        transaction.execute(
            indoc! {"
                INSERT INTO backend_table (
                    id,
                    name,
                    enabled
                )
                VALUES (?1, ?2, ?3)
            "},
            (
                backend.id.as_bytes(),
                &backend.name,
                backend.state == BackendInstanceState::Enabled,
            ),
        )?;

        for field in &backend.config.fields {
            transaction.execute(
                indoc! {"
                    INSERT INTO backend_config_table (
                        backend_id,
                        name,
                        type,
                        value
                    ) VALUES (?1, ?2, ?3, ?4)
                "},
                (
                    backend.id.as_bytes(),
                    &field.id,
                    field.value.as_type_name(),
                    field.value.as_value_boxed_slice(),
                ),
            )?;
        }
        transaction.commit()?;
        Ok(())
    }

    pub fn backends(&mut self) -> Result<Vec<BackendInstance>> {
        let transaction = self.connection.transaction()?;
        let mut backend_sql = transaction.prepare(indoc! {"
            SELECT
                id,
                name,
                enabled
            FROM
                backend_table
        "})?;

        let rows = backend_sql.query_map((), |row| {
            let id = row.get::<_, Uuid>("id")?;

            let mut backend_config_sql = transaction.prepare_cached(indoc! {"
                SELECT
                    name,
                    type,
                    value
                FROM
                    backend_config_table
                WHERE
                    backend_id = ?1
            "})?;
            let rows = backend_config_sql.query_map((id,), |row| {
                let name = row.get::<_, Box<str>>("name")?;
                let typ = row.get::<_, Box<str>>("type")?;

                Ok((
                    name,
                    ConfigValue::from_type_name_and_bytes(&typ, &row.get::<_, Vec<u8>>("value")?)
                        .map_err(|e| rusqlite::types::FromSqlError::Other(Box::new(e)))?,
                ))
            })?;

            let mut fields = Vec::new();
            for field in rows {
                let (name, value) = field?;
                fields.push(ConfigField { id: name, value });
            }
            Ok(BackendInstance {
                id: row.get::<_, Uuid>("id")?,
                name: row.get::<_, Box<str>>("name")?,
                state: if row.get::<_, bool>("enabled")? {
                    BackendInstanceState::Enabled
                } else {
                    BackendInstanceState::Disabled
                },
                config: Config { fields },
            })
        })?;
        let mut backends = Vec::new();
        for backend in rows {
            backends.push(backend?);
        }

        Ok(backends)
    }

    pub fn used_tags(&mut self) -> Result<Vec<Box<str>>> {
        let mut sql = self.connection.prepare_cached(indoc! {"
            SELECT
                tag_id
            FROM
                task_tag_table
            LEFT JOIN task_table task ON task.id = task_id
            WHERE
                task.tombstone = 0
            GROUP BY
                task_id
        "})?;

        let rows = sql.query_map((), |row| row.get::<_, Box<str>>("tag_id"))?;

        let mut tags = Vec::new();
        for tag in rows {
            tags.push(tag?);
        }
        Ok(tags)
    }

    pub fn used_projects(&mut self) -> Result<Vec<Box<str>>> {
        let mut sql = self.connection.prepare_cached(indoc! {"
            SELECT
                project
            FROM
                task_table
            WHERE
                tombstone = 0
                AND project IS NOT NULL
            GROUP BY
                project
        "})?;

        let rows = sql.query_map((), |row| row.get::<_, Box<str>>("project"))?;

        let mut projects = Vec::new();
        for project in rows {
            projects.push(project?);
        }
        Ok(projects)
    }

    pub fn toggle_backend(&mut self, id: Uuid) -> Result<bool> {
        let transaction = self.connection.transaction()?;
        transaction.execute(
            indoc! {"
                UPDATE backend_table
                SET
                    enabled = (CASE WHEN enabled = 0 THEN 1 ELSE 0 END)
                WHERE
                    id = ?1
            "},
            (id.as_bytes(),),
        )?;

        let new_state = transaction.query_row(
            "SELECT enabled FROM backend_table WHERE id = ?1",
            (id.as_bytes(),),
            |row| row.get::<_, bool>("enabled"),
        )?;
        transaction.commit()?;
        Ok(new_state)
    }

    pub fn update_backend(&mut self, backend: &BackendInstance) -> Result<()> {
        let transaction = self.connection.transaction()?;

        // TODO: Maybe instead of deleting them all,
        // figure out a nice way to delete only the tags that are old.
        transaction.execute(
            "DELETE FROM backend_config_table WHERE backend_id = ?1",
            (backend.id,),
        )?;
        let mut sql = transaction
            .prepare_cached("INSERT INTO backend_config_table (backend_id, name, type, value) VALUES (?1, ?2, ?3, ?4) ON CONFLICT DO NOTHING")?;
        for field in &backend.config.fields {
            sql.execute((
                backend.id,
                &field.id,
                field.value.as_type_name(),
                field.value.as_value_boxed_slice(),
            ))?;
        }
        drop(sql);

        transaction.execute(
            indoc! {"
                UPDATE backend_table
                SET
                    name = ?2,
                    enabled = ?3
                WHERE
                    id = ?1
            "},
            (
                backend.id.as_bytes(),
                &backend.name,
                backend.state == BackendInstanceState::Enabled,
            ),
        )?;

        transaction.commit()?;
        Ok(())
    }

    pub fn delete_backend(&mut self, id: Uuid) -> Result<()> {
        self.connection
            .execute("DELETE FROM backend_table WHERE id = ?1", (id.as_bytes(),))?;
        Ok(())
    }
}
