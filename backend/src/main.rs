mod admin;
mod analytics;
mod auth;
mod azuracast;
mod config;
mod media;
mod providers;
mod public_pair;
mod rooms;

use axum::{
    extract::{DefaultBodyLimit, Query, State},
    http::{header, HeaderMap, HeaderValue, StatusCode},
    middleware::{self, Next},
    response::Response,
    routing::{get, post},
    Json, Router,
};
use config::{Config, Provider, Settings, Store};
use futures_util::{stream, StreamExt};
use providers::{Failure, Track, PAGE_SIZE};

const CLIENT_PROTOCOL: u32 = 2;

fn current_scope(scope: &str) -> String {
    format!("mw:{CLIENT_PROTOCOL}:{scope}")
}
use serde::Deserialize;
use serde_json::{json, Value};
use std::{
    collections::{BTreeMap, VecDeque},
    sync::Arc,
    time::Duration,
};
use tokio::sync::{Mutex, Semaphore};

const MAX_OFFSET: u32 = 1000;
type ApiError = StatusCode;

struct App {
    config: Config,
    metadata: reqwest::Client,
    streaming: reqwest::Client,
    store: Store,
    analytics: Option<analytics::Analytics>,
    quotas: auth::Quota,
    auth_quota: auth::Quota,
    public_pair_quota: auth::Quota,
    pair_status_quota: auth::Quota,
    room_quota: auth::Quota,
    rooms: rooms::Rooms,
    admin_quota: auth::Quota,
    catalog_slots: Semaphore,
    media_slots: Arc<Semaphore>,
    observations: Mutex<Observations>,
}

#[derive(Default)]
struct Observations {
    providers: BTreeMap<Provider, Value>,
    errors: VecDeque<Value>,
}

impl App {
    fn attach_media(&self, track: &mut Track, subject: &str, expiration: u64) {
        if track.provider == Provider::Navidrome {
            track.audio = Some(self.media_url(subject, &track.source_id, false, expiration));
            track.image = track
                .cover_id
                .as_deref()
                .map(|id| self.media_url(subject, id, true, expiration));
        } else if track.provider == Provider::Azuracast {
            let url = azuracast::media_url(self, subject, &track.source_id, expiration);
            track.audio = Some(url.clone());
            track.download = Some(url);
        }
    }

    async fn observe(&self, provider: Provider, error: Option<Failure>) {
        let mut observations = self.observations.lock().await;
        let at = auth::now();
        let status = if let Some(error) = error {
            if observations.errors.len() >= 40 {
                observations.errors.pop_front();
            }
            observations
                .errors
                .push_back(json!({"provider": provider, "at": at, "error": error}));
            json!({"at": at, "status": "error", "error": error})
        } else {
            json!({"at": at, "status": "ok"})
        };
        observations.providers.insert(provider, status);
    }

    async fn auth_rate(&self) -> Result<(), ApiError> {
        let limit = self.store.settings.lock().await.limits.auth_per_minute;
        self.auth_quota.check(None, limit, limit)
    }

    async fn authorize(
        &self,
        token: &str,
        scope: &str,
    ) -> Result<(String, u64, Settings), ApiError> {
        let clock = auth::now();
        let (subject, expires) = auth::verify(
            &self.config.session_secret,
            token,
            &current_scope(scope),
            clock,
        )?;
        let settings = self.store.settings.lock().await;
        if !settings.active(subject, clock)
            || (subject == auth::AGENT && self.config.agent_secret.is_none())
        {
            return Err(StatusCode::UNAUTHORIZED);
        }
        self.quotas.check(
            Some(subject),
            settings.limits.client_per_minute,
            settings.limits.global_per_minute,
        )?;
        // Las solicitudes de catálogo y medios solo necesitan esta instantánea de proveedores.
        let public = settings.public_devices.contains_key(subject);
        let enabled = Provider::ALL
            .into_iter()
            .map(|provider| {
                let allowed = self.config.provider_allowed(provider)
                    && (!public || self.config.public_provider_allowed(provider));
                (provider, allowed && settings.enabled(provider))
            })
            .collect();
        let snapshot = Settings {
            enabled,
            limits: settings.limits,
            devices: BTreeMap::new(),
            public_devices: BTreeMap::new(),
        };
        Ok((subject.to_owned(), expires, snapshot))
    }

    fn media_url(&self, subject: &str, id: &str, cover: bool, expiration: u64) -> String {
        let scope = if cover { "cover" } else { "stream" };
        let token = auth::sign(
            &self.config.session_secret,
            subject,
            &current_scope(&format!("{scope}:{id}")),
            expiration,
        );
        let mut url = self.config.public_url.clone();
        let mut path = url.path_segments_mut().expect("origen HTTP válido");
        path.pop_if_empty().extend(["v1", "navidrome"]);
        if cover {
            path.push("cover");
        }
        path.push(id);
        drop(path);
        url.query_pairs_mut().append_pair("token", &token);
        url.into()
    }
}

fn router(app: Arc<App>) -> Router {
    Router::new()
        .route("/health", get(health))
        .route("/v1/version", get(|| async { Json(json!({"release": env!("CARGO_PKG_VERSION"), "client_protocol": CLIENT_PROTOCOL})) }))
        .route("/v1/session", post(session))
        .route("/v1/pair", get(pair_query).post(pair_body))
        .route("/v1/pair/prepare", post(prepare_pair))
        .route("/v1/search", get(search))
        .route("/v1/recommendations", get(recommendations))
        .route("/v1/track", get(track))
        .route("/v1/navidrome/{id}/url", get(media::renew))
        .route("/v1/navidrome/{id}", get(media::stream))
        .route("/v1/navidrome/cover/{id}", get(media::cover))
        .route("/v1/azuracast/{id}", get(azuracast::stream))
        .merge(admin::routes())
        .merge(analytics::routes())
        .merge(public_pair::routes())
        .merge(rooms::routes())
        .layer(DefaultBodyLimit::max(4096))
        .layer(middleware::from_fn(response_headers))
        .with_state(app)
}

fn http() -> reqwest::ClientBuilder {
    reqwest::Client::builder()
        .user_agent(concat!("MW-Music/", env!("CARGO_PKG_VERSION")))
        .no_proxy()
        .redirect(reqwest::redirect::Policy::none())
        .connect_timeout(Duration::from_secs(4))
        .pool_max_idle_per_host(2)
}

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let config = Config::load()?;
    let bind = config.bind;
    let store = Store::open(config.state_dir.clone()).await?;
    let analytics = if config.analytics_enabled {
        match analytics::Analytics::open(config.state_dir.join("analytics.json")).await {
            Ok(store) => Some(store),
            Err(error) => {
                eprintln!("Analytics unavailable ({:?})", error.kind());
                None
            }
        }
    } else {
        None
    };
    let app = Arc::new(App {
        config,
        metadata: http().timeout(Duration::from_secs(7)).build()?,
        streaming: http().read_timeout(Duration::from_secs(30)).build()?,
        store,
        analytics,
        quotas: auth::Quota::default(),
        auth_quota: auth::Quota::default(),
        public_pair_quota: auth::Quota::default(),
        pair_status_quota: auth::Quota::default(),
        room_quota: auth::Quota::default(),
        rooms: rooms::Rooms::default(),
        admin_quota: auth::Quota::default(),
        catalog_slots: Semaphore::new(4),
        media_slots: Arc::new(Semaphore::new(8)),
        observations: Mutex::default(),
    });
    let listener = tokio::net::TcpListener::bind(bind).await?;
    eprintln!("MW Music escucha en {}", listener.local_addr()?);
    axum::serve(listener, router(app)).await?;
    Ok(())
}

async fn response_headers(request: axum::extract::Request, next: Next) -> Response {
    let mut response = next.run(request).await;
    let headers = response.headers_mut();
    headers.insert(
        header::CACHE_CONTROL,
        HeaderValue::from_static("private, no-store"),
    );
    headers.insert(
        header::REFERRER_POLICY,
        HeaderValue::from_static("no-referrer"),
    );
    headers.insert(
        header::X_CONTENT_TYPE_OPTIONS,
        HeaderValue::from_static("nosniff"),
    );
    headers.insert(
        header::CONTENT_SECURITY_POLICY,
        HeaderValue::from_static("default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self'; font-src 'self'; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'"),
    );
    response
}

async fn health() -> Json<Value> {
    Json(json!({ "status": "ok" }))
}

fn session_grant(app: &App, subject: &str, expires: u64, now: u64) -> Json<Value> {
    Json(json!({
        "token": auth::sign(&app.config.session_secret, subject, &current_scope("catalog"), expires),
        "expires_in": expires.saturating_sub(now),
        "expires_at": expires,
    }))
}

async fn session(State(app): State<Arc<App>>, headers: HeaderMap) -> Result<Json<Value>, ApiError> {
    app.auth_rate().await?;
    if !auth::matches_secret(
        app.config.agent_secret.as_deref(),
        auth::bearer(&headers).unwrap_or_default(),
    ) {
        return Err(StatusCode::UNAUTHORIZED);
    }
    let now = auth::now();
    Ok(session_grant(
        &app,
        auth::AGENT,
        now + auth::CATALOG_TTL,
        now,
    ))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct PairCode {
    code: String,
    protocol: Option<u32>,
}

async fn pair_query(
    State(app): State<Arc<App>>,
    Query(input): Query<PairCode>,
) -> Result<Json<Value>, ApiError> {
    exchange(app, input).await
}

async fn pair_body(
    State(app): State<Arc<App>>,
    Json(input): Json<PairCode>,
) -> Result<Json<Value>, ApiError> {
    exchange(app, input).await
}

async fn prepare_pair(
    State(app): State<Arc<App>>,
    Json(input): Json<PairCode>,
) -> Result<Json<Value>, ApiError> {
    app.auth_rate().await?;
    if !auth::hex_id(&input.code, 48) {
        return Err(StatusCode::UNAUTHORIZED);
    }
    let digest = auth::digest(&input.code);
    let next_code = auth::random_hex::<24>()?;
    let now = auth::now();
    let expiration = app
        .store
        .change(|settings| {
            let (_, device) = settings
                .pending_device(&digest, now)
                .ok_or(StatusCode::UNAUTHORIZED)?;
            device.pair_digest = Some(auth::digest(&next_code));
            Ok(device.pair_until)
        })
        .await?;
    Ok(Json(
        json!({"code": next_code, "expires_in": expiration.saturating_sub(now)}),
    ))
}

async fn exchange(app: Arc<App>, input: PairCode) -> Result<Json<Value>, ApiError> {
    app.auth_rate().await?;
    if input.protocol != Some(CLIENT_PROTOCOL) {
        return Err(StatusCode::UPGRADE_REQUIRED);
    }
    if !auth::hex_id(&input.code, 48) {
        return Err(StatusCode::UNAUTHORIZED);
    }
    let digest = auth::digest(&input.code);
    let now = auth::now();
    let (subject, expires) = app
        .store
        .change(|settings| {
            let (subject, device) = settings
                .pending_device(&digest, now)
                .ok_or(StatusCode::UNAUTHORIZED)?;
            device.pair_digest = None;
            Ok((subject.clone(), device.expires_at))
        })
        .await?;
    Ok(session_grant(&app, &subject, expires, now))
}

fn catalog_token<'a>(headers: &'a HeaderMap, query: Option<&'a str>) -> Result<&'a str, ApiError> {
    match (auth::bearer(headers), query) {
        (Some(token), None) | (None, Some(token)) => Ok(token),
        _ => Err(StatusCode::UNAUTHORIZED),
    }
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Search {
    q: Option<String>,
    offset: Option<u32>,
    #[serde(default)]
    provider: Option<Provider>,
    #[serde(default)]
    token: Option<String>,
}

async fn search(
    State(app): State<Arc<App>>,
    headers: HeaderMap,
    Query(search): Query<Search>,
) -> Result<Json<Value>, ApiError> {
    catalog(app, headers, search, false).await
}

async fn recommendations(
    State(app): State<Arc<App>>,
    headers: HeaderMap,
    Query(search): Query<Search>,
) -> Result<Json<Value>, ApiError> {
    catalog(app, headers, search, true).await
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct TrackQuery {
    provider: Provider,
    id: String,
    token: Option<String>,
}

async fn track(
    State(app): State<Arc<App>>,
    headers: HeaderMap,
    Query(input): Query<TrackQuery>,
) -> Result<Json<Value>, ApiError> {
    let token = catalog_token(&headers, input.token.as_deref())?;
    let (subject, expires, settings) = app.authorize(token, "catalog").await?;
    if !providers::valid_source_id(input.provider, &input.id) {
        return Err(StatusCode::BAD_REQUEST);
    }
    if !settings.enabled(input.provider) || !app.config.configured(input.provider) {
        return Err(StatusCode::SERVICE_UNAVAILABLE);
    }
    let _slot = app
        .catalog_slots
        .try_acquire()
        .map_err(|_| StatusCode::TOO_MANY_REQUESTS)?;
    let result = providers::track(&app.metadata, &app.config, input.provider, &input.id).await;
    let mut track = match result {
        Ok(Some(track)) => track,
        Ok(None) => return Err(StatusCode::NOT_FOUND),
        Err(error) => {
            let status = if error.upstream_code == Some(404) {
                StatusCode::NOT_FOUND
            } else {
                StatusCode::BAD_GATEWAY
            };
            app.observe(input.provider, Some(error)).await;
            return Err(status);
        }
    };
    let expiration = expires.min(auth::now() + auth::MEDIA_TTL);
    app.attach_media(&mut track, &subject, expiration);
    Ok(Json(
        json!({"tracks": [track], "media_expires_at": expiration}),
    ))
}

async fn catalog(
    app: Arc<App>,
    headers: HeaderMap,
    search: Search,
    recommendations: bool,
) -> Result<Json<Value>, ApiError> {
    let token = catalog_token(&headers, search.token.as_deref())?;
    let (subject, expires, settings) = app.authorize(token, "catalog").await?;
    let raw_query = search.q.as_deref().unwrap_or_default();
    let q = raw_query.trim();
    let offset = search.offset.unwrap_or(0);
    let next = offset.saturating_add(PAGE_SIZE);
    let local_paging = search.provider == Some(Provider::Azuracast)
        || (search.provider.is_none()
            && !q.is_empty()
            && settings.enabled(Provider::Azuracast)
            && app.config.azuracast.is_some());
    let max_offset = if local_paging {
        azuracast::MAX_ENTRIES
    } else {
        MAX_OFFSET
    };
    if raw_query.len() > 200
        || raw_query.chars().any(char::is_control)
        || offset > max_offset
        || (recommendations && !q.is_empty())
    {
        return Err(StatusCode::BAD_REQUEST);
    }
    let _slot = app
        .catalog_slots
        .try_acquire()
        .map_err(|_| StatusCode::TOO_MANY_REQUESTS)?;
    let jobs = Provider::ALL
        .into_iter()
        .filter(|p| search.provider.is_none_or(|selected| selected == *p))
        .filter(|p| offset <= MAX_OFFSET || *p == Provider::Azuracast);
    let mut results = stream::iter(jobs.map(|provider| {
        let app = &app;
        let settings = &settings;
        async move {
            if !settings.enabled(provider) {
                return (provider, None, "disabled");
            }
            if !app.config.configured(provider) {
                return (provider, None, "unconfigured");
            }
            (
                provider,
                Some(providers::page(&app.metadata, &app.config, provider, q, offset).await),
                "ok",
            )
        }
    }))
    .buffered(Provider::ALL.len());
    let mut tracks: Vec<Track> = Vec::new();
    let mut statuses = BTreeMap::new();
    let mut more = false;
    let media_expiration = expires.min(auth::now() + auth::MEDIA_TTL);
    while let Some((provider, result, status)) = results.next().await {
        let info = match result {
            None => json!({"status": status, "count": 0, "has_more": false}),
            Some(Ok(mut page)) => {
                for track in &mut page.tracks {
                    app.attach_media(track, &subject, media_expiration);
                }
                let has_more = page.more && (provider == Provider::Azuracast || next <= MAX_OFFSET);
                more |= has_more;
                let status = if page.warning.is_some() {
                    "partial"
                } else {
                    "ok"
                };
                let count = page.tracks.len();
                tracks.append(&mut page.tracks);
                app.observe(provider, page.warning).await;
                json!({"status": status, "count": count, "has_more": has_more})
            }
            Some(Err(error)) => {
                app.observe(provider, Some(error)).await;
                json!({"status": "unavailable", "count": 0, "has_more": false})
            }
        };
        statuses.insert(provider, info);
    }
    Ok(Json(json!({
        "tracks": tracks,
        "providers": statuses,
        "offset": offset,
        "next_offset": (more && next <= max_offset).then_some(next),
        "media_expires_at": media_expiration,
    })))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn health_status() {
        assert_eq!(health().await.0["status"], "ok");
    }
}
