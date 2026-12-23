use std::sync::Arc;

use anyhow::{Result, bail};
use stride_api::{ConfigValue, StorageGetMethod, StorageListMethod, StorageSetMethod, TaskQuery};
use stride_engine::Engine;

#[cfg(test)]
mod tests;

const ACTIVE_CONTEXT_KEY: &str = "core.current-context";
const CONTEXT_PREFIX: &str = "context";

#[derive(Debug, Clone, PartialEq)]
pub(crate) struct ActiveContext {
    pub(crate) name: Box<str>,
    term: TaskQuery,
}

impl ActiveContext {
    pub(crate) fn term(&self) -> &TaskQuery {
        &self.term
    }
}

pub(crate) async fn handle(
    engine: &Arc<Engine>,
    command: String,
    arguments: Vec<String>,
) -> Result<()> {
    match command.as_str() {
        "define" => define(engine, &arguments).await,
        "list" => list(engine, &arguments).await,
        "show" => show(engine, &arguments).await,
        "none" => clear(engine, &arguments).await,
        "delete" => delete(engine, &arguments).await,
        name => activate(engine, name, &arguments).await,
    }
}

pub(crate) async fn active(engine: &Arc<Engine>) -> Result<Option<ActiveContext>> {
    let Some(name) = get_string(engine, ACTIVE_CONTEXT_KEY).await? else {
        return Ok(None);
    };
    let key = context_key(&name)?;
    let filter = get_string(engine, &key).await?.ok_or_else(|| {
        anyhow::anyhow!(
            "active context '{name}' is not defined; select a valid context or use `context none`"
        )
    })?;
    Ok(Some(ActiveContext {
        name,
        term: filter.parse().map_err(anyhow::Error::msg)?,
    }))
}

async fn define(engine: &Arc<Engine>, arguments: &[String]) -> Result<()> {
    let Some((name, filter_parts)) = arguments.split_first() else {
        bail!("usage: stride context define <name> <filter>");
    };
    if filter_parts.is_empty() {
        bail!("context '{name}' requires a filter");
    }
    if is_reserved_name(name) {
        bail!("context name '{name}' is reserved");
    }
    let key = context_key(name)?;
    let filter = filter_parts.join(" ");
    filter.parse::<TaskQuery>().map_err(anyhow::Error::msg)?;
    set_string(engine, key, filter.into()).await
}

async fn list(engine: &Arc<Engine>, arguments: &[String]) -> Result<()> {
    require_no_arguments("list", arguments)?;
    let result = engine
        .execute(StorageListMethod {
            repository_id: None,
            key: format!("{CONTEXT_PREFIX}.*").into(),
        })
        .await?;
    for item in result.items {
        let Some(name) = item.key.strip_prefix("context.") else {
            continue;
        };
        println!("{name}\t{}", string_value(&item.value, &item.key)?);
    }
    Ok(())
}

async fn show(engine: &Arc<Engine>, arguments: &[String]) -> Result<()> {
    require_no_arguments("show", arguments)?;
    match get_string(engine, ACTIVE_CONTEXT_KEY).await? {
        Some(name) => println!("{name}"),
        None => println!("none"),
    }
    Ok(())
}

async fn clear(engine: &Arc<Engine>, arguments: &[String]) -> Result<()> {
    require_no_arguments("none", arguments)?;
    engine
        .execute(StorageSetMethod {
            repository_id: None,
            key: ACTIVE_CONTEXT_KEY.into(),
            value: None,
        })
        .await?;
    Ok(())
}

async fn delete(engine: &Arc<Engine>, arguments: &[String]) -> Result<()> {
    let [name] = arguments else {
        bail!("usage: stride context delete <name>");
    };
    let key = context_key(name)?;
    if get_string(engine, &key).await?.is_none() {
        bail!("context '{name}' is not defined");
    }
    let mut keys = vec![key];
    if get_string(engine, ACTIVE_CONTEXT_KEY)
        .await?
        .is_some_and(|active| active.as_ref() == name)
    {
        keys.push(ACTIVE_CONTEXT_KEY.into());
    }
    for key in keys {
        engine
            .execute(StorageSetMethod {
                repository_id: None,
                key,
                value: None,
            })
            .await?;
    }

    Ok(())
}

async fn activate(engine: &Arc<Engine>, name: &str, arguments: &[String]) -> Result<()> {
    require_no_arguments(name, arguments)?;
    let key = context_key(name)?;
    if get_string(engine, &key).await?.is_none() {
        bail!("context '{name}' is not defined");
    }
    set_string(engine, ACTIVE_CONTEXT_KEY.into(), name.into()).await
}

async fn get_string(engine: &Arc<Engine>, key: &str) -> Result<Option<Box<str>>> {
    let result = engine
        .execute(StorageGetMethod {
            repository_id: None,
            items: vec![key.into()],
        })
        .await?;
    result
        .items
        .into_iter()
        .find(|item| item.key.as_ref() == key)
        .map(|item| string_value(&item.value, key))
        .transpose()
}

fn string_value(value: &ConfigValue, key: &str) -> Result<Box<str>> {
    match value {
        ConfigValue::String { value } => Ok(value.clone()),
        _ => bail!("stored context value for '{key}' is not a string"),
    }
}

async fn set_string(engine: &Arc<Engine>, key: Box<str>, value: Box<str>) -> Result<()> {
    engine
        .execute(StorageSetMethod {
            repository_id: None,
            key,
            value: Some(ConfigValue::string(value)),
        })
        .await?;
    Ok(())
}

fn context_key(name: &str) -> Result<Box<str>> {
    if name.is_empty()
        || !name.split('.').all(|part| {
            !part.is_empty()
                && part
                    .bytes()
                    .all(|byte| byte.is_ascii_alphanumeric() || byte == b'-' || byte == b'_')
        })
    {
        bail!("invalid context name '{name}'");
    }
    Ok(format!("{CONTEXT_PREFIX}.{name}").into())
}

fn is_reserved_name(name: &str) -> bool {
    matches!(name, "define" | "list" | "show" | "none" | "delete")
}

fn require_no_arguments(command: &str, arguments: &[String]) -> Result<()> {
    if arguments.is_empty() {
        Ok(())
    } else {
        bail!("context {command} does not accept arguments")
    }
}
