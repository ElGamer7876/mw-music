use crate::{
    auth,
    config::{Device, Limits, Provider},
    providers, ApiError, App,
};
use axum::{
    extract::{Path, State},
    http::{header, HeaderMap, StatusCode},
    response::Html,
    routing::{delete, get, post, put},
    Json, Router,
};
use serde::Deserialize;
use serde_json::{json, Value};
use std::sync::Arc;

pub fn routes() -> Router<Arc<App>> {
    Router::new()
        .route("/admin", get(index))
        .route("/admin/panel.js", get(script))
        .route("/admin/panel.css", get(styles))
        .route("/admin/api/status", get(status))
        .route("/admin/api/providers/{provider}", put(provider))
        .route("/admin/api/providers/{provider}/check", post(check))
        .route("/admin/api/limits", put(limits))
        .route("/admin/api/devices", post(create_device))
        .route("/admin/api/devices/{id}", delete(revoke_device))
}

async fn index(State(app): State<Arc<App>>) -> Result<Html<&'static str>, ApiError> {
    app.config
        .admin_secret
        .as_ref()
        .ok_or(StatusCode::NOT_FOUND)?;
    Ok(Html(include_str!("panel/index.html")))
}

async fn script() -> ([(header::HeaderName, &'static str); 1], &'static str) {
    (
        [(header::CONTENT_TYPE, "text/javascript; charset=utf-8")],
        include_str!("panel/panel.js"),
    )
}

async fn styles() -> ([(header::HeaderName, &'static str); 1], &'static str) {
    (
        [(header::CONTENT_TYPE, "text/css; charset=utf-8")],
        include_str!("panel/panel.css"),
    )
}

fn authorize(app: &App, headers: &HeaderMap) -> Result<(), ApiError> {
    let secret = app
        .config
        .admin_secret
        .as_deref()
        .ok_or(StatusCode::NOT_FOUND)?;
    let valid = auth::matches_secret(Some(secret), auth::bearer(headers).unwrap_or_default());
    // Cuotas de administración separadas del catálogo y del canje de códigos Lua.
    if !valid {
        app.admin_quota.check(Some("invalid"), 30, 120)?;
        return Err(StatusCode::UNAUTHORIZED);
    }
    app.admin_quota.check(Some("admin"), 90, 120)
}

async fn status(State(app): State<Arc<App>>, headers: HeaderMap) -> Result<Json<Value>, ApiError> {
    authorize(&app, &headers)?;
    let analytics = if let Some(store) = &app.analytics {
        store.summary().await
    } else {
        Value::Null
    };
    let settings = app.store.settings.lock().await;
    let observations = app.observations.lock().await;
    let providers = Provider::ALL.map(|provider| {
        let allowed = app.config.provider_allowed(provider);
        json!({
            "id": provider,
            "allowed": allowed,
            "configured": allowed && app.config.configured(provider),
            "enabled": allowed && settings.enabled(provider),
            "last_check": observations.providers.get(&provider),
        })
    });
    let at = auth::now();
    let devices: Vec<_> = settings
        .devices
        .iter()
        .chain(settings.public_devices.iter())
        .map(|(id, device)| {
            let state = if device.expires_at <= at
                || (device.pair_digest.is_some() && device.pair_until <= at)
            {
                "expired"
            } else if device.pair_digest.is_some() {
                "pending"
            } else {
                "active"
            };
            json!({"id": id, "label": device.label, "status": state,
            "expires_at": if state == "pending" { device.pair_until } else { device.expires_at }})
        })
        .collect();
    Ok(Json(json!({
        "providers": providers, "limits": settings.limits, "devices": devices,
        "errors": observations.errors.iter().rev().collect::<Vec<_>>(),
        "analytics": analytics,
    })))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Toggle {
    enabled: bool,
}

async fn provider(
    State(app): State<Arc<App>>,
    Path(provider): Path<Provider>,
    headers: HeaderMap,
    Json(input): Json<Toggle>,
) -> Result<StatusCode, ApiError> {
    authorize(&app, &headers)?;
    if !app.config.provider_allowed(provider) {
        return Err(StatusCode::FORBIDDEN);
    }
    app.store
        .change(|settings| {
            settings.enabled.insert(provider, input.enabled);
            Ok(())
        })
        .await?;
    Ok(StatusCode::NO_CONTENT)
}

async fn check(
    State(app): State<Arc<App>>,
    Path(provider): Path<Provider>,
    headers: HeaderMap,
) -> Result<Json<Value>, ApiError> {
    authorize(&app, &headers)?;
    if !app.config.provider_allowed(provider) {
        return Ok(Json(json!({"status": "disabled"})));
    }
    let _slot = app
        .catalog_slots
        .try_acquire()
        .map_err(|_| StatusCode::TOO_MANY_REQUESTS)?;
    if !app.config.configured(provider) {
        return Ok(Json(json!({"status": "unconfigured"})));
    }
    match providers::probe(&app.metadata, &app.config, provider).await {
        Ok(()) => {
            app.observe(provider, None).await;
            Ok(Json(json!({"status": "ok"})))
        }
        Err(error) => {
            let response = json!({"status": "error", "error": error});
            app.observe(provider, Some(error)).await;
            Ok(Json(response))
        }
    }
}

async fn limits(
    State(app): State<Arc<App>>,
    headers: HeaderMap,
    Json(limits): Json<Limits>,
) -> Result<StatusCode, ApiError> {
    authorize(&app, &headers)?;
    if !limits.valid() {
        return Err(StatusCode::BAD_REQUEST);
    }
    app.store
        .change(|settings| {
            settings.limits = limits;
            Ok(())
        })
        .await?;
    Ok(StatusCode::NO_CONTENT)
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct NewDevice {
    label: String,
}

async fn create_device(
    State(app): State<Arc<App>>,
    headers: HeaderMap,
    Json(input): Json<NewDevice>,
) -> Result<(StatusCode, Json<Value>), ApiError> {
    authorize(&app, &headers)?;
    let label = input.label.trim();
    if label.is_empty() || label.len() > 120 || label.chars().any(char::is_control) {
        return Err(StatusCode::BAD_REQUEST);
    }
    let now = auth::now();
    let id = auth::random_hex::<16>()?;
    let code = auth::random_hex::<24>()?;
    let pair_until = now + auth::PAIR_TTL;
    app.store
        .change(|settings| {
            settings.devices.retain(|_, device| {
                device.expires_at > now && (device.pair_digest.is_none() || device.pair_until > now)
            });
            if settings.devices.len() >= 128
                || settings.devices.contains_key(&id)
                || settings.public_devices.contains_key(&id)
            {
                return Err(StatusCode::CONFLICT);
            }
            settings.devices.insert(
                id.clone(),
                Device {
                    label: label.to_owned(),
                    expires_at: now + auth::DEVICE_TTL,
                    pair_until,
                    pair_digest: Some(auth::digest(&code)),
                },
            );
            Ok(())
        })
        .await?;
    Ok((
        StatusCode::CREATED,
        Json(json!({"id": id, "code": code, "expires_at": pair_until})),
    ))
}

async fn revoke_device(
    State(app): State<Arc<App>>,
    Path(id): Path<String>,
    headers: HeaderMap,
) -> Result<StatusCode, ApiError> {
    authorize(&app, &headers)?;
    if !auth::hex_id(&id, 32) {
        return Err(StatusCode::BAD_REQUEST);
    }
    app.store
        .change(|settings| {
            settings
                .devices
                .remove(&id)
                .or_else(|| settings.public_devices.remove(&id))
                .ok_or(StatusCode::NOT_FOUND)?;
            Ok(())
        })
        .await?;
    Ok(StatusCode::NO_CONTENT)
}
