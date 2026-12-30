use crate::{auth, config::write_state_file, App};
use axum::{extract::State, http::StatusCode, routing::post, Json, Router};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::{
    collections::{BTreeMap, BTreeSet},
    io,
    path::PathBuf,
    sync::Arc,
};
use tokio::{fs, sync::Mutex};

const KEEP_DAYS: u64 = 14;
const UIDS_PER_DAY: usize = 128;

#[derive(Clone, Copy, Deserialize, Serialize, Eq, Ord, PartialEq, PartialOrd)]
#[serde(rename_all = "snake_case")]
enum Language {
    En,
    Esn,
    Vie,
    Ptb,
    Rus,
    Other,
}

#[derive(Clone, Copy, Deserialize, Serialize, Eq, Ord, PartialEq, PartialOrd)]
#[serde(rename_all = "snake_case")]
enum Feature {
    Library,
    OnlineSearch,
    LocalPlayback,
    OnlinePlayback,
    Queue,
    Pause,
}

#[derive(Clone, Copy, Deserialize, Serialize, Eq, Ord, PartialEq, PartialOrd)]
#[serde(rename_all = "snake_case")]
enum Startup {
    UnderTwoSeconds,
    UnderFiveSeconds,
    FiveSecondsOrMore,
    Failed,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Report {
    language: Language,
    #[serde(default)]
    features: BTreeMap<Feature, u32>,
    #[serde(default)]
    startup: BTreeMap<Startup, u32>,
    uid: Option<String>,
}

#[derive(Clone, Default, Deserialize, Serialize)]
struct Day {
    languages: BTreeMap<Language, u32>,
    features: BTreeMap<Feature, u32>,
    startup: BTreeMap<Startup, u32>,
    uid_tags: BTreeSet<String>,
}

pub struct Analytics {
    path: PathBuf,
    days: Mutex<BTreeMap<u64, Day>>,
    quota: auth::Quota,
}

fn today() -> u64 {
    auth::now() / 86_400
}

fn recent(days: &mut BTreeMap<u64, Day>, day: u64) {
    days.retain(|key, _| *key <= day && day - *key < KEEP_DAYS);
}

fn add<Key: Ord + Copy>(totals: &mut BTreeMap<Key, u32>, counts: &BTreeMap<Key, u32>) {
    for (key, count) in counts {
        let total = totals.entry(*key).or_default();
        *total = total.saturating_add(*count);
    }
}

impl Analytics {
    pub async fn open(path: PathBuf) -> io::Result<Self> {
        let mut days = match fs::read(&path).await {
            Ok(bytes) if bytes.len() <= 128 * 1024 => serde_json::from_slice(&bytes)?,
            Ok(_) => {
                return Err(io::Error::new(
                    io::ErrorKind::InvalidData,
                    "Analytics file too large",
                ))
            }
            Err(error) if error.kind() == io::ErrorKind::NotFound => BTreeMap::new(),
            Err(error) => return Err(error),
        };
        let before = days.len();
        recent(&mut days, today());
        if days.len() != before {
            write_state_file(&path, &serde_json::to_vec(&days)?)?;
        }
        Ok(Self {
            path,
            days: Mutex::new(days),
            quota: auth::Quota::default(),
        })
    }

    pub async fn summary(&self) -> Value {
        let days = self.days.lock().await;
        let day = today();
        let mut total = Day::default();
        for (_, stats) in days.range(day.saturating_sub(KEEP_DAYS - 1)..=day) {
            add(&mut total.languages, &stats.languages);
            add(&mut total.features, &stats.features);
            add(&mut total.startup, &stats.startup);
        }
        json!({"days": KEEP_DAYS, "languages": total.languages, "features": total.features,
            "startup": total.startup, "uids_today": days.get(&day).map_or(0, |stats| stats.uid_tags.len())})
    }
}

pub fn routes() -> Router<Arc<App>> {
    Router::new().route("/v1/analytics", post(record))
}

async fn record(
    State(app): State<Arc<App>>,
    Json(input): Json<Report>,
) -> Result<StatusCode, StatusCode> {
    let analytics = app.analytics.as_ref().ok_or(StatusCode::NOT_FOUND)?;
    let counts = input.features.values().chain(input.startup.values());
    if counts.clone().count() == 0
        || counts.clone().any(|count| !(1..=100).contains(count))
        || input.uid.as_ref().is_some_and(|uid| {
            uid.is_empty()
                || uid.len() > 16
                || uid.starts_with('0')
                || !uid.bytes().all(|c| c.is_ascii_digit())
        })
    {
        return Err(StatusCode::BAD_REQUEST);
    }
    analytics.quota.check(None, 60, 60)?;
    let day = today();
    let mut current = analytics.days.lock().await;
    let mut next = current.clone();
    recent(&mut next, day);
    let latest = next.entry(day).or_default();
    add(
        &mut latest.languages,
        &BTreeMap::from([(input.language, 1)]),
    );
    add(&mut latest.features, &input.features);
    add(&mut latest.startup, &input.startup);
    if let Some(uid) = input.uid.filter(|_| latest.uid_tags.len() < UIDS_PER_DAY) {
        latest
            .uid_tags
            .insert(auth::analytics_tag(&app.config.session_secret, day, &uid));
    }
    let bytes = serde_json::to_vec(&next).map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?;
    write_state_file(&analytics.path, &bytes).map_err(|_| StatusCode::SERVICE_UNAVAILABLE)?;
    *current = next;
    Ok(StatusCode::NO_CONTENT)
}
