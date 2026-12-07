use std::sync::Arc;

use async_trait::async_trait;

use crate::{Engine, Result, TypedCommandHandler};

#[derive(Debug, thiserror::Error)]
#[error("invalid task query: {message}")]
struct InvalidTaskQuery {
    message: Box<str>,
}

#[derive(Debug, Clone, Copy)]
pub struct TaskQueryParseHandler;

#[async_trait]
impl TypedCommandHandler for TaskQueryParseHandler {
    type Method = crate::api::TaskQueryParseMethod;

    async fn handle(
        &self,
        _engine: Arc<Engine>,
        method: Self::Method,
    ) -> Result<crate::api::TaskQueryParseMethodResult> {
        let query = method
            .query
            .parse()
            .map_err(|message| crate::Error::Other(Box::new(InvalidTaskQuery { message })))?;
        Ok(crate::api::TaskQueryParseMethodResult { query })
    }
}
