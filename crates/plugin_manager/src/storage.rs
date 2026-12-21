use stride_api::{self as api, Method, Value};

pub(crate) fn is_valid_plugin_name(name: &str) -> bool {
    !name.is_empty()
        && name.split('.').all(|part| {
            !part.is_empty()
                && part
                    .bytes()
                    .all(|byte| byte.is_ascii_alphanumeric() || matches!(byte, b'-' | b'_'))
        })
}

pub(crate) fn sanitize_plugin_storage_call(
    plugin_name: &str,
    method: &str,
    call: &mut Value,
) -> Result<(), Box<str>> {
    let prefix = format!("plugin.{plugin_name}");
    if !is_valid_plugin_name(plugin_name) {
        return Err(format!("invalid plugin storage prefix '{prefix}'").into());
    }

    match method {
        api::StorageSetMethod::NAME => {
            let params = params_map(call)?;
            let key = string_field(params, "key")?;
            let key = qualify_key(&prefix, &key)?;
            params.insert("key".into(), Value::String(key));
        }
        api::StorageGetMethod::NAME => {
            let params = params_map(call)?;
            let Value::Array(items) = params
                .get("items")
                .cloned()
                .ok_or_else(|| Box::<str>::from("storage request is missing 'items'"))?
            else {
                return Err("storage request 'items' must be an array".into());
            };
            let items = items
                .into_iter()
                .map(|item| {
                    let Value::String(key) = item else {
                        return Err(Box::<str>::from("storage request items must be strings"));
                    };
                    Ok(Value::String(qualify_query(&prefix, &key)?))
                })
                .collect::<Result<Vec<_>, Box<str>>>()?;
            params.insert("items".into(), Value::Array(items));
        }
        api::StorageListMethod::NAME => {
            let params = params_map(call)?;
            let key = qualify_query(&prefix, &string_field(params, "key")?)?;
            params.insert("key".into(), Value::String(key));
        }
        _ => {}
    }

    Ok(())
}

fn params_map(call: &mut Value) -> Result<&mut api::Map, Box<str>> {
    match call {
        Value::Map(params) => Ok(params),
        _ => Err("storage method parameters must be an object".into()),
    }
}

fn string_field(params: &api::Map, field: &str) -> Result<Box<str>, Box<str>> {
    match params.get(field) {
        Some(Value::String(value)) => Ok(value.clone()),
        Some(_) => Err(format!("storage request '{field}' must be a string").into()),
        None => Err(format!("storage request is missing '{field}'").into()),
    }
}

fn qualify_key(prefix: &str, key: &str) -> Result<Box<str>, Box<str>> {
    if key.is_empty()
        || !key.split('.').all(|part| {
            !part.is_empty()
                && part
                    .bytes()
                    .all(|byte| byte.is_ascii_alphanumeric() || matches!(byte, b'-' | b'_'))
        })
    {
        return Err(format!("invalid plugin storage key '{key}'").into());
    }

    Ok(format!("{prefix}.{key}").into())
}

fn qualify_query(prefix: &str, query: &str) -> Result<Box<str>, Box<str>> {
    let Some(key) = query.strip_suffix(".*") else {
        return qualify_key(prefix, query);
    };
    let key = qualify_key(prefix, key)?;
    Ok(format!("{key}.*").into())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn params(entries: &[(&str, Value)]) -> Value {
        let mut map = api::Map::new();
        for (key, value) in entries {
            map.insert((*key).into(), value.clone());
        }
        Value::Map(map)
    }

    #[test]
    fn unqualified_storage_keys_are_scoped_to_the_plugin() {
        let mut call = params(&[("key", Value::String("settings.theme".into()))]);
        sanitize_plugin_storage_call("example_plugin", api::StorageSetMethod::NAME, &mut call)
            .unwrap();
        assert_eq!(
            call,
            params(&[(
                "key",
                Value::String("plugin.example_plugin.settings.theme".into())
            )])
        );
    }

    #[test]
    fn get_keys_are_qualified_as_plugin_queries() {
        let mut call = params(&[(
            "items",
            Value::Array(vec![
                Value::String("other.key".into()),
                Value::String("settings.*".into()),
            ]),
        )]);
        sanitize_plugin_storage_call("example", api::StorageGetMethod::NAME, &mut call).unwrap();
        assert_eq!(
            call,
            params(&[(
                "items",
                Value::Array(vec![
                    Value::String("plugin.example.other.key".into()),
                    Value::String("plugin.example.settings.*".into()),
                ])
            )])
        );
    }

    #[test]
    fn storage_list_is_restricted_to_the_plugin_prefix() {
        let mut call = params(&[]);
        assert!(
            sanitize_plugin_storage_call("example", api::StorageListMethod::NAME, &mut call)
                .is_err()
        );

        let mut call = params(&[("key", Value::String("settings".into()))]);
        sanitize_plugin_storage_call("example", api::StorageListMethod::NAME, &mut call).unwrap();
        assert_eq!(
            call,
            params(&[("key", Value::String("plugin.example.settings".into()))])
        );

        let mut call = params(&[("key", Value::String("settings.*".into()))]);
        sanitize_plugin_storage_call("example", api::StorageListMethod::NAME, &mut call).unwrap();
        assert_eq!(
            call,
            params(&[("key", Value::String("plugin.example.settings.*".into()))])
        );
    }

    #[test]
    fn storage_keys_and_plugin_names_are_validated() {
        let mut call = params(&[("key", Value::String("bad key".into()))]);
        assert!(
            sanitize_plugin_storage_call("example", api::StorageSetMethod::NAME, &mut call)
                .is_err()
        );

        let mut call = params(&[("key", Value::String("other:key".into()))]);
        assert!(
            sanitize_plugin_storage_call("example", api::StorageSetMethod::NAME, &mut call)
                .is_err()
        );
        assert!(
            sanitize_plugin_storage_call("../example", api::StorageSetMethod::NAME, &mut call)
                .is_err()
        );
    }
}
