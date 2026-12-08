#![allow(clippy::doc_markdown)]

use std::str::FromStr;

use chrono::Utc;
use uuid::Uuid;

use crate::{Task, TaskPriority, TaskQuery, TaskStatus};

#[cfg(test)]
mod tests;

impl TaskStatus {
    #[must_use]
    pub fn is_pending(&self) -> bool {
        *self == Self::Pending
    }
}

impl TaskPriority {
    #[must_use]
    pub fn as_str(self) -> &'static str {
        match self {
            Self::High => "H",
            Self::Medium => "M",
            Self::Low => "L",
        }
    }
}

impl Default for Task {
    fn default() -> Self {
        Self {
            id: Uuid::now_v7(),
            status: None,
            title: None,
            entry: None,
            modified: None,
            due: None,
            project: None,
            tags: Vec::new(),
            annotations: Vec::new(),
            priority: None,
            wait: None,
            depends: Vec::new(),
            udas: Vec::new(),
        }
    }
}

impl Task {
    #[must_use]
    pub fn new(title: Box<str>) -> Self {
        Self {
            title: Some(title),
            entry: Some(Utc::now()),
            status: Some(TaskStatus::Pending),
            ..Default::default()
        }
    }

    #[must_use]
    pub fn with_id(id: Uuid, title: Box<str>) -> Self {
        Task {
            id,
            title: Some(title),
            entry: Some(Utc::now()),
            status: Some(TaskStatus::Pending),
            ..Default::default()
        }
    }

    #[allow(clippy::cast_precision_loss)]
    #[must_use]
    pub fn urgency(&self) -> f32 {
        const THREE_DAYS: i64 = 3 * 24 * 60 * 60;

        let mut urgency = 0.0;
        if let Some(due) = self.due {
            let today = Utc::now();
            let delta = due - today;

            urgency += 1.0;

            let seconds = delta.num_seconds();
            if seconds < 0 {
                urgency += 11.0;
            } else if seconds <= THREE_DAYS {
                urgency += (seconds as f32 / THREE_DAYS as f32) * 11.0;
            }
        }
        if let Some(priority) = self.priority {
            match priority {
                TaskPriority::High => urgency += 6.0,
                TaskPriority::Medium => urgency += 3.0,
                TaskPriority::Low => urgency += -3.0,
            }
        }
        urgency
    }
}

impl TaskQuery {
    #[must_use]
    pub fn matches(&self, task: &Task) -> bool {
        match self {
            Self::Id { id } => task.id == *id,
            Self::Tag { tag } => task.tags.iter().any(|value| value == tag),
            Self::Project { project } => task.project.as_deref().is_some_and(|value| {
                let value = value.to_ascii_lowercase();
                let project = project.to_ascii_lowercase();
                value == project || value.starts_with(&format!("{project}."))
            }),
            Self::Priority { priority } => task.priority == Some(*priority),
            Self::Status { status } => task.status == Some(*status),
            Self::Due { due } => task.due.is_some() == *due,
            Self::Text { text } => task.title.as_deref().is_some_and(|title| {
                title
                    .to_ascii_lowercase()
                    .contains(&text.to_ascii_lowercase())
            }),
            Self::And { terms } => terms.iter().all(|term| term.matches(task)),
            Self::Or { terms } => terms.iter().any(|term| term.matches(task)),
            Self::Not { terms } => !terms.iter().all(|term| term.matches(task)),
        }
    }

    /// Formats this query using the task query text syntax.
    ///
    /// # Errors
    ///
    /// Returns an error when the query cannot be represented as text.
    pub fn format(&self) -> Result<String, Box<str>> {
        format_query(self, 0)
    }
}

impl FromStr for TaskQuery {
    type Err = Box<str>;

    fn from_str(input: &str) -> Result<Self, Self::Err> {
        QueryTermParser::new(input)?.parse()
    }
}

fn format_query(query: &TaskQuery, parent_precedence: u8) -> Result<String, Box<str>> {
    let precedence = query_precedence(query);
    let formatted = match query {
        TaskQuery::Id { .. } => {
            return Err("ID filters cannot be represented in text queries".into());
        }
        TaskQuery::Tag { tag } => format!("+{}", format_value(tag, "tag")?),
        TaskQuery::Project { project } => {
            format!("project:{}", format_value(project, "project")?)
        }
        TaskQuery::Priority { priority } => match priority {
            TaskPriority::High => "priority:high",
            TaskPriority::Medium => "priority:medium",
            TaskPriority::Low => "priority:low",
        }
        .into(),
        TaskQuery::Status { status } => match status {
            TaskStatus::Pending => "status:pending",
            TaskStatus::Done => "status:done",
            TaskStatus::Deleted => "status:deleted",
        }
        .into(),
        TaskQuery::Due { due } => format!("due:{}", if *due { "any" } else { "none" }),
        TaskQuery::Text { text } => format_value(text, "text")?.into(),
        TaskQuery::And { terms } => format_terms(terms, " and ", precedence)?,
        TaskQuery::Or { terms } => format_terms(terms, " or ", precedence)?,
        TaskQuery::Not { terms } => format_not(terms, precedence)?,
    };
    Ok(if precedence < parent_precedence {
        format!("({formatted})")
    } else {
        formatted
    })
}

fn format_terms(terms: &[TaskQuery], separator: &str, precedence: u8) -> Result<String, Box<str>> {
    if terms.is_empty() {
        return Err("query groups cannot be empty".into());
    }
    terms
        .iter()
        .map(|term| format_query(term, precedence))
        .collect::<Result<Vec<_>, _>>()
        .map(|terms| terms.join(separator))
}

fn format_not(terms: &[TaskQuery], precedence: u8) -> Result<String, Box<str>> {
    if terms.is_empty() {
        return Err("not groups cannot be empty".into());
    }
    let inner = if let [term] = terms {
        format_query(term, precedence)?
    } else {
        format!("({})", format_terms(terms, " and ", 2)?)
    };
    Ok(format!("not {inner}"))
}

fn format_value(value: &str, field: &str) -> Result<String, Box<str>> {
    if value.is_empty() {
        return Err(format!("{field} filters cannot be empty").into());
    }
    let reserved = matches!(
        value.to_ascii_lowercase().as_str(),
        "and" | "&&" | "or" | "||" | "not"
    );
    let invalid_text_prefix = field == "text" && value.starts_with(['+', '-']);
    let invalid_text_field = field == "text" && value.contains(':');
    let contains_separator = value
        .chars()
        .any(|character| character.is_whitespace() || matches!(character, '(' | ')' | '!'));
    if contains_separator || invalid_text_prefix || invalid_text_field || reserved {
        return Err(format!("'{value}' cannot be represented in a text {field} filter").into());
    }
    Ok(value.into())
}

fn query_precedence(query: &TaskQuery) -> u8 {
    match query {
        TaskQuery::Or { .. } => 1,
        TaskQuery::And { .. } => 2,
        TaskQuery::Not { .. } => 3,
        _ => 4,
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
enum QueryTermToken {
    LeftParen,
    RightParen,
    And,
    Or,
    Not,
    Word(Box<str>),
}

struct QueryTermParser {
    tokens: Vec<QueryTermToken>,
    position: usize,
}

impl QueryTermParser {
    fn new(input: &str) -> Result<Self, Box<str>> {
        let mut tokens = Vec::new();
        let mut word = String::new();
        let flush_word = |tokens: &mut Vec<QueryTermToken>, word: &mut String| {
            if !word.is_empty() {
                tokens.push(QueryTermToken::Word(std::mem::take(word).into()));
            }
        };

        for character in input.chars() {
            match character {
                '(' | ')' | '!' if word.is_empty() => tokens.push(match character {
                    '(' => QueryTermToken::LeftParen,
                    ')' => QueryTermToken::RightParen,
                    '!' => QueryTermToken::Not,
                    _ => unreachable!(),
                }),
                '(' | ')' | '!' => {
                    flush_word(&mut tokens, &mut word);
                    tokens.push(match character {
                        '(' => QueryTermToken::LeftParen,
                        ')' => QueryTermToken::RightParen,
                        '!' => QueryTermToken::Not,
                        _ => unreachable!(),
                    });
                }
                character if character.is_whitespace() => flush_word(&mut tokens, &mut word),
                _ => word.push(character),
            }
        }
        flush_word(&mut tokens, &mut word);

        for token in &mut tokens {
            if let QueryTermToken::Word(word) = token {
                *token = match word.to_ascii_lowercase().as_str() {
                    "and" | "&&" => QueryTermToken::And,
                    "or" | "||" => QueryTermToken::Or,
                    "not" => QueryTermToken::Not,
                    _ => continue,
                };
            }
        }
        if tokens.is_empty() {
            return Err("query filter cannot be empty".into());
        }
        Ok(Self {
            tokens,
            position: 0,
        })
    }

    fn parse(mut self) -> Result<TaskQuery, Box<str>> {
        let term = self.parse_or()?;
        if let Some(token) = self.peek() {
            return Err(format!("unexpected filter token {token:?}").into());
        }
        Ok(term)
    }

    fn parse_or(&mut self) -> Result<TaskQuery, Box<str>> {
        let mut term = self.parse_and()?;
        while self.consume(&QueryTermToken::Or) {
            term = TaskQuery::Or {
                terms: vec![term, self.parse_and()?],
            };
        }
        Ok(term)
    }

    fn parse_and(&mut self) -> Result<TaskQuery, Box<str>> {
        let mut term = self.parse_unary()?;
        loop {
            if self.consume(&QueryTermToken::And)
                || matches!(
                    self.peek(),
                    Some(QueryTermToken::LeftParen | QueryTermToken::Not | QueryTermToken::Word(_))
                )
            {
                term = TaskQuery::And {
                    terms: vec![term, self.parse_unary()?],
                };
            } else {
                break;
            }
        }
        Ok(term)
    }

    fn parse_unary(&mut self) -> Result<TaskQuery, Box<str>> {
        if self.consume(&QueryTermToken::Not) {
            return Ok(TaskQuery::Not {
                terms: vec![self.parse_unary()?],
            });
        }
        if self.consume(&QueryTermToken::LeftParen) {
            let term = self.parse_or()?;
            if !self.consume(&QueryTermToken::RightParen) {
                return Err("missing closing parenthesis in query filter".into());
            }
            return Ok(term);
        }
        let Some(QueryTermToken::Word(word)) = self.next() else {
            return Err("expected a filter term".into());
        };
        let term = parse_query_term(&word)?;
        if word.starts_with('-') {
            Ok(TaskQuery::Not { terms: vec![term] })
        } else {
            Ok(term)
        }
    }

    fn peek(&self) -> Option<&QueryTermToken> {
        self.tokens.get(self.position)
    }

    fn next(&mut self) -> Option<QueryTermToken> {
        let token = self.tokens.get(self.position).cloned();
        self.position += usize::from(token.is_some());
        token
    }

    fn consume(&mut self, expected: &QueryTermToken) -> bool {
        if self.peek() == Some(expected) {
            self.position += 1;
            true
        } else {
            false
        }
    }
}

fn parse_query_term(input: &str) -> Result<TaskQuery, Box<str>> {
    if let Some(tag) = input.strip_prefix(['+', '-']) {
        if tag.is_empty() {
            return Err("empty tag filter".into());
        }
        return Ok(TaskQuery::Tag { tag: tag.into() });
    }
    if let Some((field, value)) = input.split_once(':') {
        if value.is_empty() {
            return Err(format!("empty value for filter field '{field}'").into());
        }
        return match field.to_ascii_lowercase().as_str() {
            "project" | "proj" => Ok(TaskQuery::Project {
                project: value.into(),
            }),
            "priority" | "pri" => Ok(TaskQuery::Priority {
                priority: parse_query_priority(value)?,
            }),
            "status" => Ok(TaskQuery::Status {
                status: parse_query_status(value)?,
            }),
            "due" if value.eq_ignore_ascii_case("any") => Ok(TaskQuery::Due { due: true }),
            "due" if value.eq_ignore_ascii_case("none") => Ok(TaskQuery::Due { due: false }),
            _ => Err(format!("unsupported filter field '{field}'").into()),
        };
    }
    Ok(TaskQuery::Text { text: input.into() })
}

fn parse_query_priority(value: &str) -> Result<TaskPriority, Box<str>> {
    match value.to_ascii_uppercase().as_str() {
        "L" | "LOW" => Ok(TaskPriority::Low),
        "M" | "MEDIUM" => Ok(TaskPriority::Medium),
        "H" | "HIGH" => Ok(TaskPriority::High),
        _ => Err(format!("invalid priority '{value}'").into()),
    }
}

fn parse_query_status(value: &str) -> Result<TaskStatus, Box<str>> {
    match value.to_ascii_lowercase().as_str() {
        "pending" => Ok(TaskStatus::Pending),
        "done" => Ok(TaskStatus::Done),
        "deleted" => Ok(TaskStatus::Deleted),
        _ => Err(format!("invalid status '{value}'").into()),
    }
}
