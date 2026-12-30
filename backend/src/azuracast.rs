use crate::{
    auth,
    config::Provider,
    media,
    providers::{self, Page, Track, PAGE_SIZE},
    ApiError, App,
};
use axum::{
    body::Body,
    extract::{Path, Query, State},
    http::{header, HeaderMap, HeaderValue, StatusCode},
    response::Response,
};
use futures_util::stream;
use serde::Deserialize;
use std::{
    collections::HashSet,
    fs,
    io::{self, Read},
    path::{Component, Path as FilePath, PathBuf},
    sync::Arc,
};
use tokio::{
    fs::File,
    io::{AsyncReadExt, AsyncSeekExt},
};

const MAX_CATALOG_BYTES: u64 = 4 * 1024 * 1024;
pub const MAX_ENTRIES: u32 = 20_000;
const MIN_SECONDS: f64 = 30.0;
const CHUNK_SIZE: u64 = 64 * 1024;

pub struct Library {
    root: PathBuf,
    entries: Vec<Entry>,
}

#[derive(Deserialize)]
struct CatalogRow {
    id: String,
    station: String,
    path: PathBuf,
    title: String,
    artist: Option<String>,
    seconds: f64,
}

struct Entry {
    row: CatalogRow,
    keywords: String,
}

impl Entry {
    fn track(&self) -> Option<Track> {
        let mut track = Track::new(Provider::Azuracast, &self.row.id, &self.row.title)?;
        track.artist = self.row.artist.clone();
        track.duration = Some(self.row.seconds.round() as u32);
        Some(track)
    }
}

impl Library {
    pub fn open(catalog: &str, root: &str) -> Result<Self, &'static str> {
        let root = fs::canonicalize(root)
            .ok()
            .filter(|root| root.is_dir())
            .ok_or("No se encontró el directorio de medios de AzuraCast")?;
        let mut data = Vec::new();
        fs::File::open(catalog)
            .and_then(|file| file.take(MAX_CATALOG_BYTES + 1).read_to_end(&mut data))
            .map_err(|_| "No se pudo leer el catálogo de AzuraCast")?;
        if data.len() as u64 > MAX_CATALOG_BYTES {
            return Err("El catálogo de AzuraCast supera el tamaño admitido");
        }
        let rows: Vec<CatalogRow> =
            serde_json::from_slice(&data).map_err(|_| "El catálogo de AzuraCast no es válido")?;
        if rows.len() > MAX_ENTRIES as usize {
            return Err("El catálogo de AzuraCast contiene demasiadas pistas");
        }
        let mut ids = HashSet::new();
        let mut entries = Vec::new();
        for row in rows {
            if row.seconds < MIN_SECONDS || row.seconds > f64::from(u32::MAX) {
                continue;
            }
            if !providers::safe_id(&row.id)
                || !providers::safe_id(&row.station)
                || !is_mp3(&row.path)
                || !ids.insert(row.id.clone())
            {
                return Err("El catálogo de AzuraCast contiene una pista inválida o duplicada");
            }
            let keywords = format!(
                "{} {} {}",
                row.title,
                row.artist.as_deref().unwrap_or_default(),
                row.station
            )
            .to_lowercase();
            entries.push(Entry { row, keywords });
        }
        Ok(Self { root, entries })
    }

    pub fn page(&self, query: &str, offset: u32) -> Page {
        let terms = query.to_lowercase();
        let mut matches = self
            .entries
            .iter()
            .filter(|entry| {
                terms
                    .split_whitespace()
                    .all(|term| entry.keywords.contains(term))
            })
            .filter_map(Entry::track)
            .skip(offset as usize);
        let tracks: Vec<_> = matches.by_ref().take(PAGE_SIZE as usize).collect();
        Page::new(tracks, matches.next().is_some())
    }

    pub fn track(&self, id: &str) -> Option<Track> {
        self.entry(id)?.track()
    }

    fn entry(&self, id: &str) -> Option<&Entry> {
        self.entries.iter().find(|entry| entry.row.id == id)
    }

    async fn file(&self, id: &str) -> Result<File, ApiError> {
        let row = &self.entry(id).ok_or(StatusCode::NOT_FOUND)?.row;
        let path = self.root.join(&row.station).join(&row.path);
        let resolved = tokio::fs::canonicalize(path)
            .await
            .map_err(|_| StatusCode::NOT_FOUND)?;
        if !resolved.starts_with(&self.root) {
            return Err(StatusCode::NOT_FOUND);
        }
        File::open(resolved)
            .await
            .map_err(|_| StatusCode::NOT_FOUND)
    }
}

fn is_mp3(path: &FilePath) -> bool {
    path.components()
        .all(|component| matches!(component, Component::Normal(_)))
        && path
            .extension()
            .and_then(|ext| ext.to_str())
            .is_some_and(|ext| ext.eq_ignore_ascii_case("mp3"))
}

pub fn media_url(app: &App, subject: &str, id: &str, expires: u64) -> String {
    let token = auth::sign(
        &app.config.session_secret,
        subject,
        &crate::current_scope(&format!("azuracast:{id}")),
        expires,
    );
    let mut url = app.config.public_url.clone();
    url.path_segments_mut()
        .expect("origen HTTP válido")
        .pop_if_empty()
        .extend(["v1", "azuracast", id]);
    url.query_pairs_mut().append_pair("token", &token);
    url.into()
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct StreamQuery {
    token: Option<String>,
}

pub async fn stream(
    State(app): State<Arc<App>>,
    Path(id): Path<String>,
    Query(query): Query<StreamQuery>,
    headers: HeaderMap,
) -> Result<Response, ApiError> {
    if !providers::safe_id(&id) {
        return Err(StatusCode::BAD_REQUEST);
    }
    let token = query.token.as_deref().ok_or(StatusCode::UNAUTHORIZED)?;
    let (_, _, settings) = app.authorize(token, &format!("azuracast:{id}")).await?;
    let library = app
        .config
        .azuracast
        .as_ref()
        .filter(|_| settings.enabled(Provider::Azuracast))
        .ok_or(StatusCode::SERVICE_UNAVAILABLE)?;
    let range = media::range(&headers)?;
    let permit = app
        .media_slots
        .clone()
        .try_acquire_owned()
        .map_err(|_| StatusCode::TOO_MANY_REQUESTS)?;
    let mut file = library.file(&id).await?;
    let metadata = file.metadata().await.map_err(|_| StatusCode::NOT_FOUND)?;
    if !metadata.is_file() || metadata.len() == 0 {
        return Err(StatusCode::NOT_FOUND);
    }
    let total = metadata.len();
    let Some((start, end)) = byte_window(range, total) else {
        return Response::builder()
            .status(StatusCode::RANGE_NOT_SATISFIABLE)
            .header(header::CONTENT_RANGE, format!("bytes */{total}"))
            .body(Body::empty())
            .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR);
    };
    file.seek(io::SeekFrom::Start(start))
        .await
        .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?;
    let count = end - start + 1;
    let mut response = Response::builder()
        .header(header::CONTENT_TYPE, "audio/mpeg")
        .header(header::ACCEPT_RANGES, "bytes")
        .header(header::CONTENT_LENGTH, count);
    if range.is_some() {
        response = response.status(StatusCode::PARTIAL_CONTENT).header(
            header::CONTENT_RANGE,
            format!("bytes {start}-{end}/{total}"),
        );
    }
    let chunks = stream::try_unfold(
        (file, count, permit),
        |(mut file, left, permit)| async move {
            if left == 0 {
                return Ok::<_, io::Error>(None);
            }
            let size = left.min(CHUNK_SIZE);
            let mut chunk = vec![0; size as usize];
            file.read_exact(&mut chunk).await?;
            Ok(Some((chunk, (file, left - size, permit))))
        },
    );
    response
        .body(Body::from_stream(chunks))
        .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)
}

fn byte_window(range: Option<&HeaderValue>, total: u64) -> Option<(u64, u64)> {
    let last = total.checked_sub(1)?;
    let Some(range) = range else {
        return Some((0, last));
    };
    let (start, end) = range
        .to_str()
        .ok()?
        .strip_prefix("bytes=")?
        .split_once('-')?;
    if start.is_empty() {
        return Some((total.saturating_sub(end.parse::<u64>().ok()?), last));
    }
    let start = start.parse::<u64>().ok()?;
    if start >= total {
        return None;
    }
    let end = if end.is_empty() {
        last
    } else {
        last.min(end.parse::<u64>().ok()?)
    };
    Some((start, end))
}
