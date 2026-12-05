use anyhow::{Result, bail};
use stride_api::{Task, TaskPriority, TaskStatus};

#[cfg(test)]
mod tests;

#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) enum TaskFilter {
    And(Box<Self>, Box<Self>),
    Or(Box<Self>, Box<Self>),
    Not(Box<Self>),
    Term(FilterTerm),
}

impl TaskFilter {
    pub(crate) fn parse(input: &str) -> Result<Self> {
        Parser::new(input)?.parse()
    }

    pub(crate) fn matches(&self, task: &Task) -> bool {
        match self {
            Self::And(left, right) => left.matches(task) && right.matches(task),
            Self::Or(left, right) => left.matches(task) || right.matches(task),
            Self::Not(filter) => !filter.matches(task),
            Self::Term(term) => term.matches(task),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) enum FilterTerm {
    Tag(Box<str>),
    Project(Box<str>),
    Priority(TaskPriority),
    Status(TaskStatus),
    Due(bool),
    Text(Box<str>),
}

impl FilterTerm {
    pub(crate) fn parse(input: &str) -> Result<Self> {
        if let Some(tag) = input.strip_prefix('+') {
            if tag.is_empty() {
                bail!("empty tag filter");
            }
            return Ok(Self::Tag(tag.into()));
        }
        if let Some(tag) = input.strip_prefix('-') {
            if tag.is_empty() {
                bail!("empty tag filter");
            }
            return Ok(Self::Tag(tag.into()));
        }
        if let Some((field, value)) = input.split_once(':') {
            if value.is_empty() {
                bail!("empty value for filter field '{field}'");
            }
            return match field.to_ascii_lowercase().as_str() {
                "project" | "proj" => Ok(Self::Project(value.into())),
                "priority" | "pri" => Ok(Self::Priority(parse_priority(value)?)),
                "status" => Ok(Self::Status(parse_status(value)?)),
                "due" if value.eq_ignore_ascii_case("any") => Ok(Self::Due(true)),
                "due" if value.eq_ignore_ascii_case("none") => Ok(Self::Due(false)),
                _ => bail!("unsupported filter field '{field}'"),
            };
        }
        Ok(Self::Text(input.into()))
    }

    pub(crate) fn matches(&self, task: &Task) -> bool {
        match self {
            Self::Tag(tag) => task.tags.iter().any(|value| value == tag),
            Self::Project(project) => task.project.as_deref().is_some_and(|value| {
                let value = value.to_ascii_lowercase();
                let project = project.to_ascii_lowercase();
                value == project || value.starts_with(&format!("{project}."))
            }),
            Self::Priority(priority) => task.priority == Some(*priority),
            Self::Status(status) => task.status == Some(*status),
            Self::Due(expected) => task.due.is_some() == *expected,
            Self::Text(text) => task.title.as_deref().is_some_and(|title| {
                title
                    .to_ascii_lowercase()
                    .contains(&text.to_ascii_lowercase())
            }),
        }
    }
}

fn parse_priority(value: &str) -> Result<TaskPriority> {
    match value.to_ascii_uppercase().as_str() {
        "L" | "LOW" => Ok(TaskPriority::Low),
        "M" | "MEDIUM" => Ok(TaskPriority::Medium),
        "H" | "HIGH" => Ok(TaskPriority::High),
        _ => bail!("invalid priority '{value}'"),
    }
}

fn parse_status(value: &str) -> Result<TaskStatus> {
    match value.to_ascii_lowercase().as_str() {
        "pending" => Ok(TaskStatus::Pending),
        "done" => Ok(TaskStatus::Done),
        "deleted" => Ok(TaskStatus::Deleted),
        _ => bail!("invalid status '{value}'"),
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) enum Token {
    LeftParen,
    RightParen,
    And,
    Or,
    Not,
    Word(Box<str>),
}

struct Parser {
    tokens: Vec<Token>,
    position: usize,
}

impl Parser {
    pub(crate) fn new(input: &str) -> Result<Self> {
        let mut tokens = Vec::new();
        let mut word = String::new();
        let flush_word = |tokens: &mut Vec<Token>, word: &mut String| {
            if !word.is_empty() {
                tokens.push(Token::Word(std::mem::take(word).into()));
            }
        };

        for character in input.chars() {
            match character {
                '(' | ')' | '!' if word.is_empty() => {
                    tokens.push(match character {
                        '(' => Token::LeftParen,
                        ')' => Token::RightParen,
                        '!' => Token::Not,
                        _ => unreachable!(),
                    });
                }
                '(' | ')' | '!' => {
                    flush_word(&mut tokens, &mut word);
                    tokens.push(match character {
                        '(' => Token::LeftParen,
                        ')' => Token::RightParen,
                        '!' => Token::Not,
                        _ => unreachable!(),
                    });
                }
                character if character.is_whitespace() => flush_word(&mut tokens, &mut word),
                _ => word.push(character),
            }
        }
        flush_word(&mut tokens, &mut word);

        for token in &mut tokens {
            if let Token::Word(word) = token {
                *token = match word.to_ascii_lowercase().as_str() {
                    "and" | "&&" => Token::And,
                    "or" | "||" => Token::Or,
                    "not" => Token::Not,
                    _ => continue,
                };
            }
        }
        if tokens.is_empty() {
            bail!("context filter cannot be empty");
        }
        Ok(Self {
            tokens,
            position: 0,
        })
    }

    pub(crate) fn parse(mut self) -> Result<TaskFilter> {
        let filter = self.parse_or()?;
        if let Some(token) = self.peek() {
            bail!("unexpected filter token {token:?}");
        }
        Ok(filter)
    }

    pub(crate) fn parse_or(&mut self) -> Result<TaskFilter> {
        let mut filter = self.parse_and()?;
        while self.consume(&Token::Or) {
            filter = TaskFilter::Or(Box::new(filter), Box::new(self.parse_and()?));
        }
        Ok(filter)
    }

    pub(crate) fn parse_and(&mut self) -> Result<TaskFilter> {
        let mut filter = self.parse_unary()?;
        loop {
            if self.consume(&Token::And)
                || matches!(
                    self.peek(),
                    Some(Token::LeftParen | Token::Not | Token::Word(_))
                )
            {
                filter = TaskFilter::And(Box::new(filter), Box::new(self.parse_unary()?));
            } else {
                break;
            }
        }
        Ok(filter)
    }

    pub(crate) fn parse_unary(&mut self) -> Result<TaskFilter> {
        if self.consume(&Token::Not) {
            return Ok(TaskFilter::Not(Box::new(self.parse_unary()?)));
        }
        if self.consume(&Token::LeftParen) {
            let filter = self.parse_or()?;
            if !self.consume(&Token::RightParen) {
                bail!("missing closing parenthesis in context filter");
            }
            return Ok(filter);
        }
        let Some(Token::Word(word)) = self.next() else {
            bail!("expected a filter term");
        };
        let term = FilterTerm::parse(&word)?;
        if word.starts_with('-') {
            Ok(TaskFilter::Not(Box::new(TaskFilter::Term(term))))
        } else {
            Ok(TaskFilter::Term(term))
        }
    }

    pub(crate) fn peek(&self) -> Option<&Token> {
        self.tokens.get(self.position)
    }

    pub(crate) fn next(&mut self) -> Option<Token> {
        let token = self.tokens.get(self.position).cloned();
        self.position += usize::from(token.is_some());
        token
    }

    pub(crate) fn consume(&mut self, expected: &Token) -> bool {
        if self.peek() == Some(expected) {
            self.position += 1;
            true
        } else {
            false
        }
    }
}
