use crate::config::{Config, Navidrome, Provider};
use futures_util::{stream, StreamExt};
use reqwest::{Client, RequestBuilder, Url};
use serde::Serialize;
use serde_json::Value;
use std::{collections::HashSet, time::Duration};

pub const PAGE_SIZE: u32 = 20;
const META_MAX_BYTES: usize = 768 * 1024;
const ARCHIVE_ROWS: u32 = 5;
const ARCHIVE_PER_ITEM: usize = 4;
const ARCHIVE_FILTER: &str =
    "mediatype:audio AND collection:opensource_audio AND licenseurl:[* TO *]";
const AUDIUS: &str = "https://api.audius.co/v1/tracks";
const JAMENDO: &str = "https://api.jamendo.com/v3.0/tracks/";

#[derive(Debug, Serialize)]
pub struct Failure {
    pub kind: &'static str,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub upstream_code: Option<i64>,
}

impl Failure {
    pub fn new(kind: &'static str) -> Self {
        Self {
            kind,
            upstream_code: None,
        }
    }

    fn upstream(kind: &'static str, code: i64) -> Self {
        Self {
            kind,
            upstream_code: Some(code),
        }
    }

    pub fn request(error: reqwest::Error) -> Self {
        if error.is_timeout() {
            Self::new("tiempo_agotado")
        } else if error.is_connect() {
            Self::new("conexion")
        } else {
            Self::new("respuesta_incompleta")
        }
    }
}

#[derive(Debug, Serialize)]
pub struct Track {
    pub id: String,
    pub provider: Provider,
    pub source_id: String,
    pub title: String,
    pub artist: Option<String>,
    pub duration: Option<u32>,
    pub audio: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub download: Option<String>,
    pub image: Option<String>,
    pub license: Option<String>,
    #[serde(skip)]
    pub cover_id: Option<String>,
}

impl Track {
    pub(crate) fn new(provider: Provider, id: &str, title: &str) -> Option<Self> {
        let title = label(title)?;
        Some(Self {
            id: format!("{}:{id}", provider.name()),
            provider,
            source_id: id.to_owned(),
            title,
            artist: None,
            duration: None,
            audio: None,
            download: None,
            image: None,
            license: None,
            cover_id: None,
        })
    }
}

pub struct Page {
    pub tracks: Vec<Track>,
    pub more: bool,
    pub warning: Option<Failure>,
}

impl Page {
    pub(crate) fn new(tracks: Vec<Track>, more: bool) -> Self {
        let mut ids = HashSet::new();
        let mut tracks = tracks;
        tracks.retain(|track| ids.insert(track.id.clone()));
        Self {
            tracks,
            more,
            warning: None,
        }
    }
}

fn label(raw: &str) -> Option<String> {
    let raw = raw.trim();
    if raw.is_empty() {
        return None;
    }
    Some(
        raw.chars()
            .filter(|c| !c.is_control())
            .take(320)
            .collect::<String>(),
    )
    .filter(|value| !value.is_empty())
}

fn artist(value: &Value) -> Option<String> {
    match value {
        Value::String(name) => label(name),
        Value::Array(names) => label(
            &names
                .iter()
                .take(8)
                .filter_map(Value::as_str)
                .collect::<Vec<_>>()
                .join(", "),
        ),
        _ => None,
    }
}

fn duration(value: &Value) -> Option<u32> {
    let seconds = match value {
        Value::Number(number) => number.as_f64()?,
        Value::String(text) => {
            let mut total = 0.0;
            for part in text.split(':') {
                let seconds = part.parse::<f64>().ok()?;
                if !seconds.is_finite() || seconds < 0.0 {
                    return None;
                }
                total = total * 60.0 + seconds;
            }
            total
        }
        _ => return None,
    };
    (seconds.is_finite() && seconds >= 0.0 && seconds <= u32::MAX as f64)
        .then(|| seconds.round() as u32)
}

fn https(value: &Value) -> Option<String> {
    let raw = value.as_str()?;
    if raw.len() > 2048 {
        return None;
    }
    let url = Url::parse(raw).ok()?;
    (url.scheme() == "https"
        && url.domain().is_some()
        && url.username().is_empty()
        && url.password().is_none())
    .then(|| url.to_string())
}

fn jamendo_url(value: &Value) -> Option<String> {
    if let Some(url) = https(value) {
        return Some(url);
    }
    let raw = value.as_str()?;
    if raw.len() > 2048 {
        return None;
    }
    let mut url = Url::parse(raw).ok()?;
    let host = url.domain()?;
    if url.scheme() != "http"
        || !host.ends_with(".jamendo.com")
        || url.port().is_some()
        || !url.username().is_empty()
        || url.password().is_some()
    {
        return None;
    }
    url.set_scheme("https").ok()?;
    Some(url.into())
}

pub fn safe_id(id: &str) -> bool {
    (1..=128).contains(&id.len())
        && id
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b"-_".contains(&b))
}

async fn fetch_json(request: RequestBuilder) -> Result<Value, Failure> {
    let mut response = request.send().await.map_err(Failure::request)?;
    if !response.status().is_success() {
        return Err(Failure::upstream("http", response.status().as_u16().into()));
    }
    let mut bytes = Vec::new();
    while let Some(chunk) = response.chunk().await.map_err(Failure::request)? {
        if bytes.len() + chunk.len() > META_MAX_BYTES {
            return Err(Failure::new("respuesta_demasiado_grande"));
        }
        bytes.extend_from_slice(&chunk);
    }
    serde_json::from_slice(&bytes).map_err(|_| Failure::new("json_invalido"))
}

pub async fn page(
    client: &Client,
    config: &Config,
    provider: Provider,
    query: &str,
    offset: u32,
) -> Result<Page, Failure> {
    tokio::time::timeout(Duration::from_secs(15), async {
        match provider {
            Provider::Jamendo => jamendo(client, config, query, offset, None).await,
            Provider::Audius => audius(client, config, query, offset, None).await,
            Provider::Archive => archive(client, query, offset).await,
            Provider::Navidrome => navidrome(client, config, query, offset, None).await,
            Provider::Azuracast => config
                .azuracast
                .as_ref()
                .map(|library| library.page(query, offset))
                .ok_or_else(|| Failure::new("sin_configurar")),
        }
    })
    .await
    .map_err(|_| Failure::new("tiempo_agotado"))?
}

pub fn valid_source_id(provider: Provider, id: &str) -> bool {
    match provider {
        Provider::Archive => id.split_once(':').is_some_and(|(item, name)| {
            archive_id(item)
                && !name.is_empty()
                && name.len() <= 280
                && !name.chars().any(char::is_control)
        }),
        _ => safe_id(id),
    }
}

pub async fn track(
    client: &Client,
    config: &Config,
    provider: Provider,
    id: &str,
) -> Result<Option<Track>, Failure> {
    let tracks = match provider {
        Provider::Jamendo => jamendo(client, config, "", 0, Some(id)).await?.tracks,
        Provider::Audius => audius(client, config, "", 0, Some(id)).await?.tracks,
        Provider::Navidrome => navidrome(client, config, "", 0, Some(id)).await?.tracks,
        Provider::Azuracast => {
            return Ok(config
                .azuracast
                .as_ref()
                .and_then(|library| library.track(id)));
        }
        Provider::Archive => {
            let item = id.split_once(':').expect("valid_source_id").0;
            archive_item(client, &serde_json::json!({"identifier": item})).await?
        }
    };
    Ok(tracks.into_iter().find(|track| track.source_id == id))
}

pub async fn probe(client: &Client, config: &Config, provider: Provider) -> Result<(), Failure> {
    if provider == Provider::Navidrome {
        let nav = config
            .navidrome
            .as_ref()
            .ok_or(Failure::new("sin_configurar"))?;
        subsonic(fetch_json(nav_request(client, nav, "ping")).await?)?;
        return Ok(());
    }
    if provider == Provider::Archive {
        archive_index(client, "", 1, 1).await?;
        return Ok(());
    }
    page(client, config, provider, "", 0).await.map(|_| ())
}

async fn jamendo(
    client: &Client,
    config: &Config,
    query: &str,
    offset: u32,
    id: Option<&str>,
) -> Result<Page, Failure> {
    let key = config
        .jamendo
        .as_deref()
        .ok_or(Failure::new("sin_configurar"))?;
    let mut request = client
        .get(JAMENDO)
        .query(&[
            ("client_id", key),
            ("format", "json"),
            ("audioformat", "mp31"),
            ("audiodlformat", "mp31"),
            ("type", "single+albumtrack"),
        ])
        .query(&[("limit", PAGE_SIZE + 1), ("offset", offset)]);
    request = if let Some(id) = id {
        request.query(&[("id", id)])
    } else if query.is_empty() {
        request.query(&[("order", "popularity_week")])
    } else {
        request.query(&[("search", query)])
    };
    let data = fetch_json(request).await?;
    let code = data["headers"]["code"]
        .as_i64()
        .ok_or(Failure::new("respuesta_invalida"))?;
    if code != 0 {
        return Err(Failure::upstream("jamendo_api", code));
    }
    let rows = data["results"]
        .as_array()
        .ok_or(Failure::new("respuesta_invalida"))?;
    let tracks = rows
        .iter()
        .take(PAGE_SIZE as usize)
        .filter_map(|row| {
            let id = row["id"].as_str().filter(|id| safe_id(id))?;
            let mut track = Track::new(Provider::Jamendo, id, row["name"].as_str()?)?;
            track.artist = artist(&row["artist_name"]);
            track.duration = duration(&row["duration"]);
            track.audio = Some(jamendo_url(&row["audio"])?);
            if row["audiodownload_allowed"].as_bool() == Some(true) {
                track.download = jamendo_url(&row["audiodownload"]);
            }
            track.image = jamendo_url(&row["image"]).or_else(|| jamendo_url(&row["album_image"]));
            track.license = creative_commons(&row["license_ccurl"]);
            Some(track)
        })
        .collect();
    Ok(Page::new(tracks, rows.len() > PAGE_SIZE as usize))
}

async fn audius(
    client: &Client,
    config: &Config,
    query: &str,
    offset: u32,
    id: Option<&str>,
) -> Result<Page, Failure> {
    let endpoint = if let Some(id) = id {
        id
    } else if query.is_empty() {
        "trending"
    } else {
        "search"
    };
    let mut request = client
        .get(format!("{AUDIUS}/{endpoint}"))
        .query(&[("app_name", "MWMusic")])
        .query(&[("limit", PAGE_SIZE + 1), ("offset", offset)]);
    if id.is_none() && !query.is_empty() {
        request = request.query(&[("query", query)]);
    }
    if let Some(key) = &config.audius {
        request = request.header("authorization", key.clone());
    }
    let data = fetch_json(request).await?;
    let rows = match &data["data"] {
        Value::Array(rows) => rows.as_slice(),
        row @ Value::Object(_) if id.is_some() => std::slice::from_ref(row),
        _ => return Err(Failure::new("respuesta_invalida")),
    };
    let tracks = rows
        .iter()
        .take(PAGE_SIZE as usize)
        .filter_map(|row| {
            if row["is_streamable"].as_bool() == Some(false)
                || row["is_stream_gated"].as_bool() == Some(true)
                || row["is_available"].as_bool() == Some(false)
                || row["is_unlisted"].as_bool() == Some(true)
                || row["is_delete"].as_bool() == Some(true)
            {
                return None;
            }
            let id = row["id"].as_str().filter(|id| safe_id(id))?;
            let mut track = Track::new(Provider::Audius, id, row["title"].as_str()?)?;
            track.artist = artist(&row["user"]["name"]);
            track.duration = duration(&row["duration"]);
            // La API entrega un enlace directo temporal que evita el redireccionamiento del endpoint de streaming.
            track.audio = https(&row["stream"]["url"])
                .or_else(|| Some(format!("{AUDIUS}/{id}/stream?app_name=MWMusic")));
            let original_mp3 = row["orig_filename"]
                .as_str()
                .is_some_and(|name| name.to_ascii_lowercase().ends_with(".mp3"));
            if original_mp3
                && row["is_downloadable"].as_bool() == Some(true)
                && row["is_download_gated"].as_bool() != Some(true)
            {
                track.download = https(&row["download"]["url"]);
            }
            track.image =
                https(&row["artwork"]["150x150"]).or_else(|| https(&row["artwork"]["480x480"]));
            track.license = row["license"].as_str().and_then(label);
            Some(track)
        })
        .collect();
    Ok(Page::new(tracks, rows.len() > PAGE_SIZE as usize))
}

async fn archive_index(
    client: &Client,
    query: &str,
    rows: u32,
    page: u32,
) -> Result<Value, Failure> {
    let escaped = query.replace('\\', "\\\\").replace('"', "\\\"");
    let query = if escaped.is_empty() {
        ARCHIVE_FILTER.to_owned()
    } else {
        format!(r#"{ARCHIVE_FILTER} AND (title:"{escaped}" OR creator:"{escaped}")"#)
    };
    let request = client
        .get("https://archive.org/advancedsearch.php")
        .query(&[
            ("q", query.as_str()),
            ("output", "json"),
            ("fl[]", "identifier"),
            ("fl[]", "title"),
            ("fl[]", "creator"),
        ])
        .query(&[("rows", rows), ("page", page)]);
    let request = if escaped.is_empty() {
        request.query(&[("sort[]", "downloads desc"), ("sort[]", "identifier asc")])
    } else {
        request
    };
    let data = fetch_json(request).await?;
    if !data["response"]["docs"].is_array() || !data["response"]["numFound"].is_u64() {
        return Err(Failure::new("respuesta_invalida"));
    }
    Ok(data)
}

async fn archive(client: &Client, query: &str, offset: u32) -> Result<Page, Failure> {
    let block = offset / PAGE_SIZE;
    let skip = (offset % PAGE_SIZE) as usize;
    let first = archive_index(client, query, ARCHIVE_ROWS, block + 1).await?;
    let count = first["response"]["numFound"].as_u64().unwrap_or_default();
    let mut docs = first["response"]["docs"]
        .as_array()
        .cloned()
        .unwrap_or_default();
    if skip != 0 && count > u64::from((block + 1) * ARCHIVE_ROWS) {
        let next = archive_index(client, query, ARCHIVE_ROWS, block + 2).await?;
        docs.extend(
            next["response"]["docs"]
                .as_array()
                .into_iter()
                .flatten()
                .cloned(),
        );
    }
    let mut results = stream::iter(docs.into_iter().enumerate().filter_map(|(index, doc)| {
        let slot = index * ARCHIVE_PER_ITEM;
        (slot + ARCHIVE_PER_ITEM > skip && slot < skip + PAGE_SIZE as usize)
            .then_some(async move { (slot, archive_item(client, &doc).await) })
    }))
    .buffered(3);
    let mut tracks = Vec::new();
    let mut warning = None;
    let mut items_checked = 0;
    while let Some((slot, result)) = results.next().await {
        match result {
            Ok(item) => {
                items_checked += 1;
                tracks.extend(item.into_iter().enumerate().filter_map(|(index, track)| {
                    (skip..skip + PAGE_SIZE as usize)
                        .contains(&(slot + index))
                        .then_some(track)
                }));
            }
            Err(error) => warning = Some(error),
        }
    }
    if items_checked == 0 {
        if let Some(error) = warning {
            return Err(error);
        }
    }
    let mut page = Page::new(
        tracks,
        count.saturating_mul(ARCHIVE_PER_ITEM as u64) > u64::from(offset + PAGE_SIZE),
    );
    page.warning = warning;
    Ok(page)
}

fn creative_commons(value: &Value) -> Option<String> {
    let raw = value
        .as_str()
        .or_else(|| value.as_array()?.first()?.as_str())?;
    let mut url = Url::parse(raw).ok()?;
    if !matches!(url.scheme(), "http" | "https")
        || url.host_str() != Some("creativecommons.org")
        || !url.username().is_empty()
        || url.password().is_some()
        || url.port().is_some()
        || !(url.path().starts_with("/licenses/") || url.path().starts_with("/publicdomain/"))
    {
        return None;
    }
    url.set_scheme("https").ok()?;
    Some(url.to_string())
}

fn archive_id(id: &str) -> bool {
    (1..=128).contains(&id.len())
        && id.as_bytes()[0].is_ascii_alphanumeric()
        && id
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b"-_.".contains(&b))
}

async fn archive_item(client: &Client, doc: &Value) -> Result<Vec<Track>, Failure> {
    let Some(id) = doc["identifier"].as_str().filter(|id| archive_id(id)) else {
        return Ok(Vec::new());
    };
    let meta = fetch_json(client.get(format!("https://archive.org/metadata/{id}"))).await?;
    let Some(license) = creative_commons(&meta["metadata"]["licenseurl"]) else {
        return Ok(Vec::new());
    };
    let files = meta["files"]
        .as_array()
        .ok_or(Failure::new("respuesta_invalida"))?;
    let mut variants = HashSet::new();
    Ok(files
        .iter()
        .filter_map(|file| {
            if !file["format"].as_str()?.contains("MP3")
                || matches!(file["private"].as_str(), Some("true" | "1"))
                || file["private"].as_bool() == Some(true)
            {
                return None;
            }
            let name = file["name"].as_str()?;
            let parts: Vec<_> = name.split('/').collect();
            if name.len() > 280
                || name.contains('\\')
                || name.chars().any(char::is_control)
                || parts.iter().any(|p| matches!(*p, "" | "." | ".."))
            {
                return None;
            }
            let canonical = file["original"].as_str().unwrap_or(name);
            if !variants.insert(canonical) {
                return None;
            }
            let mut url = Url::parse("https://archive.org/download").ok()?;
            url.path_segments_mut().ok()?.push(id).extend(parts);
            let title = file["title"]
                .as_str()
                .or(doc["title"].as_str())
                .or(meta["metadata"]["title"].as_str())
                .unwrap_or(name);
            let mut track = Track::new(Provider::Archive, &format!("{id}:{name}"), title)?;
            track.artist = artist(&file["artist"])
                .or_else(|| artist(&doc["creator"]))
                .or_else(|| artist(&meta["metadata"]["creator"]));
            track.duration = duration(&file["length"]).or_else(|| duration(&file["duration"]));
            track.audio = Some(url.to_string());
            track.download = track.audio.clone();
            track.image = Some(format!("https://archive.org/services/img/{id}"));
            track.license = Some(license.clone());
            Some(track)
        })
        .take(ARCHIVE_PER_ITEM)
        .collect())
}

pub fn nav_request(client: &Client, nav: &Navidrome, endpoint: &str) -> RequestBuilder {
    let mut url = nav.base.clone();
    url.path_segments_mut()
        .expect("origen HTTP")
        .pop_if_empty()
        .push("rest")
        .push(&format!("{endpoint}.view"));
    client.get(url).query(&[
        ("u", nav.user.as_str()),
        ("t", nav.token.as_str()),
        ("s", nav.salt.as_str()),
        ("v", "1.16.1"),
        ("c", "MWMusic"),
        ("f", "json"),
    ])
}

fn subsonic(data: Value) -> Result<Value, Failure> {
    let response = &data["subsonic-response"];
    if response["status"] == "ok" {
        return Ok(response.clone());
    }
    Err(response["error"]["code"].as_i64().map_or_else(
        || Failure::new("respuesta_invalida"),
        |code| Failure::upstream("subsonic_api", code),
    ))
}

async fn navidrome(
    client: &Client,
    config: &Config,
    query: &str,
    offset: u32,
    id: Option<&str>,
) -> Result<Page, Failure> {
    let nav = config
        .navidrome
        .as_ref()
        .ok_or(Failure::new("sin_configurar"))?;
    if id.is_none() && query.is_empty() && offset > 0 {
        return Ok(Page::new(Vec::new(), false));
    }
    let (node, request) = if let Some(id) = id {
        (
            "song",
            nav_request(client, nav, "getSong").query(&[("id", id)]),
        )
    } else if query.is_empty() {
        (
            "randomSongs",
            nav_request(client, nav, "getRandomSongs").query(&[("size", PAGE_SIZE)]),
        )
    } else {
        (
            "searchResult3",
            nav_request(client, nav, "search3")
                .query(&[("query", query)])
                .query(&[
                    ("songCount", PAGE_SIZE + 1),
                    ("songOffset", offset),
                    ("artistCount", 0),
                    ("albumCount", 0),
                ]),
        )
    };
    let response = subsonic(fetch_json(request).await?)?;
    let value = if id.is_some() {
        &response[node]
    } else {
        &response[node]["song"]
    };
    let rows = match value {
        Value::Null => &[][..],
        Value::Array(rows) => rows.as_slice(),
        row @ Value::Object(_) if id.is_some() => std::slice::from_ref(row),
        _ => return Err(Failure::new("respuesta_invalida")),
    };
    let tracks = rows
        .iter()
        .take(PAGE_SIZE as usize)
        .filter_map(|row| {
            let id = row["id"].as_str().filter(|id| safe_id(id))?;
            let mut track = Track::new(Provider::Navidrome, id, row["title"].as_str()?)?;
            track.artist = artist(&row["artist"]);
            track.duration = duration(&row["duration"]);
            track.cover_id = row["coverArt"]
                .as_str()
                .filter(|id| safe_id(id))
                .map(str::to_owned);
            Some(track)
        })
        .collect();
    Ok(Page::new(
        tracks,
        !query.is_empty() && rows.len() > PAGE_SIZE as usize,
    ))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn durations_and_licenses() {
        assert_eq!(duration(&serde_json::json!("1:02.8")), Some(63));
        assert_eq!(duration(&serde_json::json!("-1:02")), None);
        assert_eq!(duration(&serde_json::json!(138)), Some(138));
        assert!(creative_commons(&serde_json::json!(
            "http://creativecommons.org/licenses/by/4.0/"
        ))
        .is_some());
        assert!(creative_commons(&serde_json::json!(
            "https://creativecommons.org.example.org/licenses/by/4.0/"
        ))
        .is_none());
    }

    #[test]
    fn track_ids_have_provider_namespace() {
        let jamendo = Track::new(Provider::Jamendo, "123", "Pista").unwrap();
        let navidrome = Track::new(Provider::Navidrome, "123", "Pista").unwrap();
        assert_ne!(jamendo.id, navidrome.id);
        assert!(!safe_id("../otra-ruta"));
    }
}
