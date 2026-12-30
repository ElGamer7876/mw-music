use crate::{
    auth,
    config::{Device, MAX_PUBLIC_DEVICES},
    ApiError, App,
};
use axum::{
    extract::{Path, State},
    http::{header, HeaderMap, HeaderValue, StatusCode},
    response::Html,
    routing::{get, post},
    Json, Router,
};
use serde_json::{json, Value};
use std::sync::Arc;

const PUBLIC_CODES_PER_MINUTE: u32 = 20;

pub fn routes() -> Router<Arc<App>> {
    Router::new()
        .route("/", get(|| async { Html(include_str!("pair/index.html")) }))
        .route("/v1/pair/public", post(issue))
        .route("/v1/pair/public/{receipt}", get(status))
        .route(
            "/mw-icon.png",
            get(|| async {
                (
                    [(header::CONTENT_TYPE, "image/png")],
                    include_bytes!("pair/mw-icon.png").as_slice(),
                )
            }),
        )
        .route(
            "/space-grotesk.woff2",
            get(|| async {
                (
                    [(header::CONTENT_TYPE, "font/woff2")],
                    include_bytes!("pair/space-grotesk.woff2").as_slice(),
                )
            }),
        )
        .route(
            "/pair.css",
            get(|| async {
                (
                    [(header::CONTENT_TYPE, "text/css; charset=utf-8")],
                    include_str!("pair/pair.css"),
                )
            }),
        )
        .route(
            "/pair.js",
            get(|| async {
                (
                    [(header::CONTENT_TYPE, "text/javascript; charset=utf-8")],
                    include_str!("pair/pair.js"),
                )
            }),
        )
}

async fn issue(
    State(app): State<Arc<App>>,
    headers: HeaderMap,
) -> Result<(StatusCode, Json<Value>), ApiError> {
    let origin = app.config.public_url.origin().ascii_serialization();
    if headers
        .get(header::ORIGIN)
        .and_then(|value| value.to_str().ok())
        != Some(origin.as_str())
    {
        return Err(StatusCode::FORBIDDEN);
    }
    app.public_pair_quota
        .check(None, PUBLIC_CODES_PER_MINUTE, PUBLIC_CODES_PER_MINUTE)?;
    let now = auth::now();
    let code = auth::random_hex::<24>()?;
    let id = auth::random_hex::<16>()?;
    app.store
        .change(|settings| {
            settings.public_devices.retain(|_, device| {
                device.expires_at > now && (device.pair_digest.is_none() || device.pair_until > now)
            });
            if settings.public_devices.len() >= MAX_PUBLIC_DEVICES {
                return Err(StatusCode::TOO_MANY_REQUESTS);
            }
            if settings.devices.contains_key(&id) || settings.public_devices.contains_key(&id) {
                return Err(StatusCode::SERVICE_UNAVAILABLE);
            }
            settings.public_devices.insert(
                id.clone(),
                Device {
                    label: "Public portal".into(),
                    expires_at: now + auth::DEVICE_TTL,
                    pair_until: now + auth::PAIR_TTL,
                    pair_digest: Some(auth::digest(&code)),
                },
            );
            Ok(())
        })
        .await?;
    Ok((
        StatusCode::CREATED,
        Json(
            json!({"code": code, "expires_in": auth::PAIR_TTL, "receipt": id,
            "site": app.config.site_url.as_ref().map(|url| url.as_str())}),
        ),
    ))
}

async fn status(
    State(app): State<Arc<App>>,
    Path(receipt): Path<String>,
    request: HeaderMap,
) -> Result<(HeaderMap, Json<Value>), ApiError> {
    if !auth::hex_id(&receipt, 32) {
        return Err(StatusCode::NOT_FOUND);
    }
    app.pair_status_quota.check(Some(&receipt), 30, 600)?;
    let now = auth::now();
    let settings = app.store.settings.lock().await;
    let device = settings.public_devices.get(&receipt);
    let state = match device {
        Some(device) if device.expires_at > now && device.pair_digest.is_none() => "linked",
        Some(device) if device.expires_at > now && device.pair_until > now => "pending",
        _ => "expired",
    };
    let mut headers = HeaderMap::new();
    if let Some(site) = &app.config.site_url {
        let origin = site.origin().ascii_serialization();
        headers.insert(header::VARY, HeaderValue::from_static("Origin"));
        if let Ok(origin) = HeaderValue::from_str(&origin) {
            if request.get(header::ORIGIN) == Some(&origin) {
                headers.insert(header::ACCESS_CONTROL_ALLOW_ORIGIN, origin);
            }
        }
    }
    Ok((headers, Json(json!({"status": state}))))
}
