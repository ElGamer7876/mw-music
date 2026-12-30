use crate::{auth, ApiError, App};
use axum::{
    extract::{Path, State},
    http::{HeaderMap, StatusCode},
    routing::get,
    Json, Router,
};
use serde::{Deserialize, Serialize};
use std::{collections::HashMap, sync::Arc};
use tokio::sync::Mutex;

const ROOM_TTL: u64 = 3600;
const MAX_ROOMS: usize = 128;

#[derive(Clone, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct Snapshot {
    revision: u64,
    players: u16,
    current: Option<u32>,
    queue: Vec<u32>,
}

#[derive(Default)]
pub struct Rooms(Mutex<HashMap<String, (u64, Snapshot)>>);

pub fn routes() -> Router<Arc<App>> {
    Router::new().route("/v1/rooms/{room}", get(read).put(publish))
}

fn authorize(app: &App, headers: &HeaderMap, room: &str) -> Result<(), ApiError> {
    if !auth::matches_secret(
        app.config.room_secret.as_deref(),
        auth::bearer(headers).unwrap_or_default(),
    ) {
        return Err(StatusCode::UNAUTHORIZED);
    }
    if room.is_empty()
        || room.len() > 64
        || !room
            .bytes()
            .all(|c| c.is_ascii_alphanumeric() || c == b'-' || c == b'_')
    {
        return Err(StatusCode::BAD_REQUEST);
    }
    app.room_quota.check(Some(room), 60, 400)
}

async fn read(
    State(app): State<Arc<App>>,
    Path(room): Path<String>,
    headers: HeaderMap,
) -> Result<Json<Snapshot>, ApiError> {
    authorize(&app, &headers, &room)?;
    let rooms = app.rooms.0.lock().await;
    let (_, snapshot) = rooms
        .get(&room)
        .filter(|(until, _)| *until > auth::now())
        .ok_or(StatusCode::NOT_FOUND)?;
    Ok(Json(snapshot.clone()))
}

async fn publish(
    State(app): State<Arc<App>>,
    Path(room): Path<String>,
    headers: HeaderMap,
    Json(input): Json<Snapshot>,
) -> Result<StatusCode, ApiError> {
    authorize(&app, &headers, &room)?;
    if input.revision == 0
        || input.players > 1000
        || input.current == Some(0)
        || input.queue.len() > 30
        || input.queue.contains(&0)
        || (input.players == 0 && (input.current.is_some() || !input.queue.is_empty()))
    {
        return Err(StatusCode::BAD_REQUEST);
    }
    let now = auth::now();
    let mut rooms = app.rooms.0.lock().await;
    rooms.retain(|_, (until, _)| *until > now);
    if let Some((_, previous)) = rooms.get(&room) {
        if previous.revision >= input.revision {
            return Err(StatusCode::CONFLICT);
        }
    } else if rooms.len() >= MAX_ROOMS {
        return Err(StatusCode::SERVICE_UNAVAILABLE);
    }
    rooms.insert(room, (now + ROOM_TTL, input));
    Ok(StatusCode::NO_CONTENT)
}
