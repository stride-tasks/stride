use super::*;

fn task(title: &str, project: &str, tags: &[&str]) -> Task {
    let mut task = Task::new(title.into());
    task.project = Some(project.into());
    task.tags = tags.iter().copied().map(Into::into).collect();
    task
}

#[test]
fn combines_tag_filters_with_precedence() -> Result<(), Box<str>> {
    let filter = "+work or +freelance -personal".parse::<TaskQuery>()?;
    assert!(filter.matches(&task("job", "paid.work", &["work"])));
    assert!(filter.matches(&task("client", "paid.work", &["freelance"])));
    assert!(filter.matches(&task("home", "paid.work", &["work", "personal"])));
    assert!(!filter.matches(&task(
        "client home",
        "paid.work",
        &["freelance", "personal"]
    )));
    Ok(())
}

#[test]
fn parentheses_change_precedence() -> Result<(), Box<str>> {
    let filter = "(+work or +freelance) -personal".parse::<TaskQuery>()?;
    assert!(filter.matches(&task("job", "paid.work", &["work"])));
    assert!(!filter.matches(&task("job", "paid.work", &["work", "personal"])));
    assert!(filter.matches(&task("client", "paid.work", &["freelance"])));
    Ok(())
}

#[test]
fn filters_task_fields() -> Result<(), Box<str>> {
    let filter = "project:paid priority:high status:pending".parse::<TaskQuery>()?;
    let mut task = task("send invoice", "paid.client", &[]);
    task.priority = Some(TaskPriority::High);
    assert!(filter.matches(&task));
    task.priority = Some(TaskPriority::Low);
    assert!(!filter.matches(&task));
    Ok(())
}

#[test]
fn formats_query_with_precedence() -> Result<(), Box<str>> {
    let query = TaskQuery::And {
        terms: vec![
            TaskQuery::Or {
                terms: vec![
                    TaskQuery::Tag { tag: "work".into() },
                    TaskQuery::Tag {
                        tag: "freelance".into(),
                    },
                ],
            },
            TaskQuery::Not {
                terms: vec![TaskQuery::Project {
                    project: "archive".into(),
                }],
            },
        ],
    };

    let formatted = query.format()?;
    assert_eq!(formatted, "(+work or +freelance) and not project:archive");
    assert_eq!(formatted.parse::<TaskQuery>()?, query);
    Ok(())
}

#[test]
fn rejects_query_that_text_cannot_represent() {
    let query = TaskQuery::Text {
        text: "two words".into(),
    };
    assert!(query.format().is_err());
}
