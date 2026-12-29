use crate::{auth, catalog_token, config::Provider, providers, ApiError, App};
use axum::{
    body::Body,
    extract::{Path, Query, State},
    http::{header, HeaderMap, HeaderValue, StatusCode},
    response::Response,
    Json,
};
use futures_util::StreamExt;
use serde::Deserialize;
use serde_json::{json, Value};
use std::sync::Arc;

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct TokenQuery {
    token: Option<String>,
}

pub async fn renew(
    State(app): State<Arc<App>>,
    Path(id): Path<String>,
    Query(query): Query<TokenQuery>,
    headers: HeaderMap,
) -> Result<Json<Value>, ApiError> {
    require_id(&id)?;
    let token = catalog_token(&headers, query.token.as_deref())?;
    let (subject, expires, settings) = app.authorize(token, "catalog").await?;
    if !settings.enabled(Provider::Navidrome) || app.config.navidrome.is_none() {
        return Err(StatusCode::SERVICE_UNAVAILABLE);
    }
    let expiry = expires.min(auth::now() + auth::MEDIA_TTL);
    Ok(Json(
        json!({"audio": app.media_url(&subject, &id, false, expiry), "expires_at": expiry}),
    ))
}

pub async fn stream(
    State(app): State<Arc<App>>,
    Path(id): Path<String>,
    Query(query): Query<TokenQuery>,
    headers: HeaderMap,
) -> Result<Response, ApiError> {
    proxy(app, id, query, &headers, false).await
}

pub async fn cover(
    State(app): State<Arc<App>>,
    Path(id): Path<String>,
    Query(query): Query<TokenQuery>,
    headers: HeaderMap,
) -> Result<Response, ApiError> {
    proxy(app, id, query, &headers, true).await
}

fn require_id(id: &str) -> Result<(), ApiError> {
    if providers::safe_id(id) {
        Ok(())
    } else {
        Err(StatusCode::BAD_REQUEST)
    }
}

pub(crate) fn range(headers: &HeaderMap) -> Result<Option<&HeaderValue>, ApiError> {
    let invalid = StatusCode::BAD_REQUEST;
    let mut values = headers.get_all(header::RANGE).iter();
    let Some(value) = values.next() else {
        return Ok(None);
    };
    if values.next().is_some() {
        return Err(invalid);
    }
    let range = value
        .to_str()
        .ok()
        .and_then(|s| s.strip_prefix("bytes="))
        .ok_or(invalid)?;
    let (start, end) = range.split_once('-').ok_or(invalid)?;
    let valid_number = |s: &str| {
        if !s.is_empty() && s.bytes().all(|b| b.is_ascii_digit()) {
            s.parse::<u64>().ok()
        } else {
            None
        }
    };
    let valid = if start.is_empty() {
        valid_number(end).is_some_and(|n| n > 0)
    } else if end.is_empty() {
        valid_number(start).is_some()
    } else {
        valid_number(start)
            .zip(valid_number(end))
            .is_some_and(|(start, end)| start <= end)
    };
    valid.then_some(Some(value)).ok_or(invalid)
}

async fn proxy(
    app: Arc<App>,
    id: String,
    query: TokenQuery,
    headers: &HeaderMap,
    cover: bool,
) -> Result<Response, ApiError> {
    require_id(&id)?;
    let scope = if cover { "cover" } else { "stream" };
    let token = query.token.as_deref().ok_or(StatusCode::UNAUTHORIZED)?;
    let (_, _, settings) = app.authorize(token, &format!("{scope}:{id}")).await?;
    let nav = app
        .config
        .navidrome
        .as_ref()
        .filter(|_| settings.enabled(Provider::Navidrome))
        .ok_or(StatusCode::SERVICE_UNAVAILABLE)?;
    let permit = app
        .media_slots
        .clone()
        .try_acquire_owned()
        .map_err(|_| StatusCode::TOO_MANY_REQUESTS)?;
    let range = if cover { None } else { range(headers)? };
    let request = if cover {
        providers::nav_request(&app.streaming, nav, "getCoverArt")
            .query(&[("id", id.as_str()), ("size", "300")])
    } else {
        let mut request = providers::nav_request(&app.streaming, nav, "stream")
            .query(&[("id", id.as_str()), ("format", nav.format.as_str())])
            .header(header::ACCEPT_ENCODING, "identity");
        if nav.bitrate != 0 {
            request = request.query(&[("maxBitRate", nav.bitrate)]);
        }
        if let Some(range) = range {
            request = request.header(header::RANGE, range);
        }
        request
    };
    let upstream = match request.send().await {
        Ok(response) => response,
        Err(error) => {
            let status = if error.is_timeout() {
                StatusCode::GATEWAY_TIMEOUT
            } else {
                StatusCode::BAD_GATEWAY
            };
            app.observe(
                Provider::Navidrome,
                Some(providers::Failure::request(error)),
            )
            .await;
            return Err(status);
        }
    };
    let status = upstream.status();
    if matches!(
        status,
        StatusCode::NOT_FOUND | StatusCode::RANGE_NOT_SATISFIABLE
    ) {
        let mut response = Response::builder().status(status);
        if let Some(value) = upstream.headers().get(header::CONTENT_RANGE) {
            response = response.header(header::CONTENT_RANGE, value);
        }
        return response
            .body(Body::empty())
            .map_err(|_| StatusCode::BAD_GATEWAY);
    }
    if status != StatusCode::OK && !(range.is_some() && status == StatusCode::PARTIAL_CONTENT) {
        app.observe(
            Provider::Navidrome,
            Some(providers::Failure {
                kind: "http_medios",
                upstream_code: Some(status.as_u16().into()),
            }),
        )
        .await;
        return Err(StatusCode::BAD_GATEWAY);
    }
    let content_type = upstream
        .headers()
        .get(header::CONTENT_TYPE)
        .and_then(|value| value.to_str().ok())
        .unwrap_or("")
        .split(';')
        .next()
        .unwrap_or("")
        .trim();
    let valid_type = if cover {
        matches!(
            content_type,
            "image/jpeg" | "image/png" | "image/webp" | "image/gif" | "image/avif"
        )
    } else {
        content_type.starts_with("audio/") || content_type == "application/octet-stream"
    };
    if !valid_type
        || (status == StatusCode::PARTIAL_CONTENT
            && !upstream
                .headers()
                .get(header::CONTENT_RANGE)
                .and_then(|value| value.to_str().ok())
                .is_some_and(|value| value.starts_with("bytes ")))
    {
        app.observe(
            Provider::Navidrome,
            Some(providers::Failure::new("medio_invalido")),
        )
        .await;
        return Err(StatusCode::BAD_GATEWAY);
    }
    let mut response = Response::builder()
        .status(status)
        .header("x-accel-buffering", "no");
    for name in [
        header::CONTENT_TYPE,
        header::CONTENT_LENGTH,
        header::CONTENT_RANGE,
        header::ACCEPT_RANGES,
    ] {
        if let Some(value) = upstream.headers().get(&name) {
            response = response.header(name, value);
        }
    }
    let stream = upstream.bytes_stream().map(move |chunk| {
        // El permiso vive hasta que finaliza o se cancela el cuerpo de la respuesta.
        let _permit = &permit;
        chunk
    });
    response
        .body(Body::from_stream(stream))
        .map_err(|_| StatusCode::BAD_GATEWAY)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn range_accepts_single_byte_ranges() {
        for raw in ["bytes=0-7", "bytes=5-", "bytes=-8"] {
            let mut headers = HeaderMap::new();
            headers.insert(header::RANGE, HeaderValue::from_static(raw));
            assert!(range(&headers).unwrap().is_some());
        }
        for raw in [
            "bytes=0-7,9-10",
            "bytes=9-1",
            "bytes=-0",
            "bytes=+1-2",
            "seconds=1-2",
            "bytes=-",
        ] {
            let mut headers = HeaderMap::new();
            headers.insert(header::RANGE, HeaderValue::from_static(raw));
            assert_eq!(range(&headers), Err(StatusCode::BAD_REQUEST));
        }
    }
}
