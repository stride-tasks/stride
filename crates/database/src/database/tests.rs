use std::sync::Arc;

use chrono::DateTime;
use stride_api::{Task, TaskQuery, TaskQueryTerm, TaskStatus};
use stride_crdt::{
    actor::ActorId,
    change::{Change, Operation, Sequence, TaskOperation},
    hlc::{Clock, SystemTimeProvider},
};
use stride_sqlite::StorageTransaction;
use uuid::Uuid;

use crate::{Database, Result};

fn init() -> Result<Database> {
    let time_provider = Arc::new(SystemTimeProvider::default());
    let clock = Clock::new(time_provider);

    let actor_id = ActorId::new(Uuid::max());
    let mut db = Database::open_in_memory(actor_id, clock)?;
    db.apply_migrations()?;
    Ok(db)
}

#[test]
fn add_operations_task_create() -> Result<(), Box<dyn std::error::Error>> {
    let timestamp = 10_000_000_000;
    let date = DateTime::from_timestamp_micros(timestamp).unwrap();

    let mut db = init()?;

    // let operations = vec![
    //     Operation {
    //         timestamp: date,
    //         kind: Some(OperationKind::TaskCreate { id: Uuid::nil() }),
    //     },
    //     Operation {
    //         timestamp: date,
    //         kind: Some(OperationKind::TaskModifyTitle {
    //             id: Uuid::nil(),
    //             new: Some("Testing".into()),
    //             old: None,
    //         }),
    //     },
    //     Operation {
    //         timestamp: date,
    //         kind: Some(OperationKind::TaskModifyEntry {
    //             id: Uuid::nil(),
    //             new: Some(date),
    //             old: None,
    //         }),
    //     },
    // ];
    let change = Change {
        actor_id: db.actor_id,
        sequence: Sequence::new(1),
        timestamp: db.clock.tick()?,
        operations: vec![
            Operation {
                row_id: Uuid::nil().into(),
                kind: TaskOperation::ModifyTitle {
                    title: "Testing".into(),
                }
                .into(),
            },
            Operation {
                row_id: Uuid::nil().into(),
                kind: TaskOperation::ModifyStatus {
                    status: TaskStatus::Pending,
                }
                .into(),
            },
            Operation {
                row_id: Uuid::nil().into(),
                kind: TaskOperation::ModifyEntry { entry: date }.into(),
            },
        ],
    };
    let mut transaction = db.task_transaction()?;
    transaction.apply_change(&change)?;
    transaction.commit()?;

    let tasks = db.all_tasks()?;

    assert_eq!(tasks.len(), 1);

    let mut task = Task::with_id(Uuid::nil(), "Testing".into());
    task.entry = Some(date);
    assert_eq!(tasks[0], task);

    Ok(())
}

#[test]
fn task_dependency_is_persisted() -> Result<(), Box<dyn std::error::Error>> {
    let mut db = init()?;
    let dependency = Task::new("Dependency".into());
    let mut task = Task::new("Task".into());
    task.depends.push(dependency.id);

    let mut transaction = db.task_transaction()?;
    transaction.insert_task(&dependency)?;
    transaction.insert_task(&task)?;
    transaction.commit()?;

    let dependency_count =
        db.connection
            .query_row("SELECT COUNT(*) FROM task_dependency_table", (), |row| {
                row.get::<_, usize>(0)
            })?;
    assert_eq!(dependency_count, 1);
    assert_eq!(db.task_by_id(task.id)?.unwrap().depends, task.depends);

    Ok(())
}

#[test]
fn storage_is_available_after_migrations() -> Result<(), Box<dyn std::error::Error>> {
    let mut db = init()?;

    let transaction = db.transaction()?;
    let storage = StorageTransaction::new(transaction);
    storage.set(
        "test:key",
        &stride_api::ConfigValue::Boolean { value: true },
    )?;
    assert_eq!(storage.list()?.len(), 1);
    Ok(())
}

#[test]
fn task_query_composes_filter_terms() -> Result<(), Box<dyn std::error::Error>> {
    let mut db = init()?;
    let mut work = Task::new("work".into());
    work.tags.push("work".into());
    let mut personal = Task::new("personal".into());
    personal.tags.extend(["work".into(), "personal".into()]);
    let mut freelance = Task::new("freelance".into());
    freelance.tags.push("freelance".into());

    let mut transaction = db.task_transaction()?;
    transaction.insert_task(&work)?;
    transaction.insert_task(&personal)?;
    transaction.insert_task(&freelance)?;
    transaction.commit()?;

    let term = "(+work or +freelance) -personal"
        .parse::<TaskQueryTerm>()
        .map_err(|error| std::io::Error::other(error.to_string()))?;
    let tasks = db.task_query(&TaskQuery::Filter {
        terms: vec![term],
        statuses: vec![TaskStatus::Pending],
        limit: None,
    })?;

    let ids = tasks.iter().map(|task| task.id).collect::<Vec<_>>();
    assert!(ids.contains(&work.id));
    assert!(ids.contains(&freelance.id));
    assert!(!ids.contains(&personal.id));
    Ok(())
}
