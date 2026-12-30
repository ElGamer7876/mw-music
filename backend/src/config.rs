use crate::{auth, azuracast::Library};
use axum::http::StatusCode;
use reqwest::{header::HeaderValue, Url};
use serde::{Deserialize, Serialize};
use std::{
    collections::{BTreeMap, BTreeSet},
    env, io,
    net::SocketAddr,
    path::{Path, PathBuf},
};
use tokio::{fs, sync::Mutex};

pub const MAX_PUBLIC_DEVICES: usize = 256;

#[derive(Clone, Copy, Debug, Deserialize, Eq, Ord, PartialEq, PartialOrd, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum Provider {
    Jamendo,
    Audius,
    Archive,
    Navidrome,
    Azuracast,
}

impl Provider {
    pub const ALL: [Self; 5] = [
        Self::Jamendo,
        Self::Audius,
        Self::Archive,
        Self::Navidrome,
        Self::Azuracast,
    ];

    pub fn name(self) -> &'static str {
        match self {
            Self::Jamendo => "jamendo",
            Self::Audius => "audius",
            Self::Archive => "archive",
            Self::Navidrome => "navidrome",
            Self::Azuracast => "azuracast",
        }
    }
}

pub struct Config {
    pub bind: SocketAddr,
    pub public_url: Url,
    pub site_url: Option<Url>,
    pub state_dir: PathBuf,
    pub analytics_enabled: bool,
    pub session_secret: String,
    pub agent_secret: Option<String>,
    pub admin_secret: Option<String>,
    pub room_secret: Option<String>,
    pub jamendo: Option<String>,
    pub audius: Option<HeaderValue>,
    pub navidrome: Option<Navidrome>,
    pub azuracast: Option<Library>,
    providers: BTreeSet<Provider>,
    public_providers: BTreeSet<Provider>,
}

pub struct Navidrome {
    pub base: Url,
    pub user: String,
    pub token: String,
    pub salt: String,
    pub format: String,
    pub bitrate: u32,
}

fn value(name: &str) -> Option<String> {
    env::var(name).ok().filter(|s| !s.is_empty())
}

fn secret(name: &str) -> Result<Option<String>, String> {
    let secret = value(name);
    if secret.as_deref().is_some_and(|s| !auth::valid_secret(s)) {
        return Err(format!(
            "{name} requiere entre 32 y 256 caracteres ASCII sin espacios"
        ));
    }
    Ok(secret)
}

fn parse_url(raw: &str, allow_local_http: bool) -> Option<Url> {
    let url = Url::parse(raw).ok()?;
    let host = url.host_str()?;
    let local = matches!(host, "127.0.0.1" | "localhost" | "[::1]");
    if (url.scheme() == "https" || (url.scheme() == "http" && (allow_local_http || local)))
        && url.username().is_empty()
        && url.password().is_none()
        && url.query().is_none()
        && url.fragment().is_none()
    {
        return Some(url);
    }
    None
}

fn provider_selection(
    name: &str,
    raw: Option<&str>,
    supported: &[Provider],
) -> Result<BTreeSet<Provider>, String> {
    match raw.map(str::trim).filter(|raw| !raw.is_empty()) {
        None => Ok(supported.iter().copied().collect()),
        Some("none") => Ok(BTreeSet::new()),
        Some(raw) => raw
            .split(',')
            .map(|item| {
                supported
                    .iter()
                    .copied()
                    .find(|provider| provider.name() == item.trim())
                    .ok_or_else(|| format!("{name}: proveedor no válido o no permitido"))
            })
            .collect(),
    }
}

impl Config {
    pub fn load() -> Result<Self, String> {
        let session_secret = secret("SESSION_SECRET")?.ok_or("Falta SESSION_SECRET")?;
        let agent_secret = secret("AGENT_SECRET")?;
        let admin_secret = secret("ADMIN_SECRET")?;
        let room_secret = secret("MW_ROOM_SECRET")?;
        if agent_secret.as_ref() == Some(&session_secret)
            || admin_secret.as_ref() == Some(&session_secret)
            || (agent_secret.is_some() && agent_secret == admin_secret)
            || room_secret.as_ref().is_some_and(|room| {
                room == &session_secret
                    || Some(room) == agent_secret.as_ref()
                    || Some(room) == admin_secret.as_ref()
            })
        {
            return Err("Server secrets must be different".into());
        }

        let public_raw = value("MW_PUBLIC_URL").ok_or("MW_PUBLIC_URL is required")?;
        let public_url = parse_url(&public_raw, false)
            .filter(|url| url.path() == "/")
            .ok_or("MW_PUBLIC_URL debe ser un origen HTTPS o HTTP de loopback")?;
        let site_url = value("MW_SITE_URL")
            .map(|raw| {
                parse_url(&raw, false)
                    .filter(|url| url.path() == "/")
                    .ok_or("MW_SITE_URL must be an HTTPS or loopback origin")
            })
            .transpose()?;
        let bind = value("MW_BIND")
            .as_deref()
            .unwrap_or("0.0.0.0:8080")
            .parse()
            .map_err(|_| "MW_BIND debe ser una dirección IP con puerto")?;
        let providers = provider_selection(
            "MW_PROVIDERS",
            value("MW_PROVIDERS").as_deref(),
            &Provider::ALL,
        )?;
        let public_providers = provider_selection(
            "MW_PUBLIC_PROVIDERS",
            value("MW_PUBLIC_PROVIDERS").as_deref(),
            &[
                Provider::Jamendo,
                Provider::Audius,
                Provider::Archive,
                Provider::Azuracast,
            ],
        )?;
        let jamendo = providers
            .contains(&Provider::Jamendo)
            .then(|| value("JAMENDO_CLIENT_ID"))
            .flatten();
        let audius = providers
            .contains(&Provider::Audius)
            .then(|| value("AUDIUS_API_KEY"))
            .flatten()
            .map(|key| HeaderValue::from_str(&format!("Bearer {key}")))
            .transpose()
            .map_err(|_| "AUDIUS_API_KEY no es válida")?;
        let navidrome = if providers.contains(&Provider::Navidrome) {
            Self::navidrome()?
        } else {
            None
        };
        let azuracast = providers
            .contains(&Provider::Azuracast)
            .then(|| value("AZURACAST_CATALOG"))
            .flatten()
            .map(|catalog| {
                let root = value("AZURACAST_MEDIA_ROOT").ok_or("Falta AZURACAST_MEDIA_ROOT")?;
                Library::open(&catalog, &root)
            })
            .transpose()?;
        Ok(Self {
            bind,
            public_url,
            site_url,
            state_dir: value("MW_STATE_DIR")
                .unwrap_or_else(|| "data".into())
                .into(),
            analytics_enabled: value("MW_ANALYTICS_ENABLED").as_deref() == Some("true"),
            session_secret,
            agent_secret,
            admin_secret,
            room_secret,
            jamendo,
            audius,
            navidrome,
            azuracast,
            providers,
            public_providers,
        })
    }

    fn navidrome() -> Result<Option<Navidrome>, String> {
        let Some(raw) = value("NAVIDROME_URL") else {
            return Ok(None);
        };
        // Solo el operador fija este origen. El cliente nunca puede enviar una URL de destino.
        let base = parse_url(
            &raw,
            value("NAVIDROME_ALLOW_HTTP").as_deref() == Some("true"),
        )
        .ok_or(
            "NAVIDROME_URL no es válida. Para HTTP privado configure NAVIDROME_ALLOW_HTTP=true",
        )?;
        let user = value("NAVIDROME_USER")
            .filter(|s| s.len() <= 128)
            .ok_or("Falta NAVIDROME_USER válido")?;
        let token = value("NAVIDROME_TOKEN")
            .filter(|s| auth::hex_id(s, 32))
            .ok_or("Falta NAVIDROME_TOKEN de 32 dígitos hexadecimales")?;
        let salt = value("NAVIDROME_SALT")
            .filter(|s| (6..=128).contains(&s.len()))
            .ok_or("Falta NAVIDROME_SALT válido")?;
        let format = value("NAVIDROME_FORMAT").unwrap_or_else(|| "mp3".into());
        let bitrate = value("NAVIDROME_MAX_BITRATE")
            .as_deref()
            .unwrap_or("0")
            .parse::<u32>()
            .ok()
            .filter(|bitrate| *bitrate <= 320)
            .ok_or("NAVIDROME_MAX_BITRATE debe estar entre 0 y 320")?;
        if !matches!(format.as_str(), "raw" | "mp3") || (format == "raw" && bitrate != 0) {
            return Err("NAVIDROME_FORMAT admite mp3 o raw, y raw requiere bitrate 0".into());
        }
        Ok(Some(Navidrome {
            base,
            user,
            token,
            salt,
            format,
            bitrate,
        }))
    }

    pub fn configured(&self, provider: Provider) -> bool {
        match provider {
            Provider::Jamendo => self.jamendo.is_some(),
            Provider::Navidrome => self.navidrome.is_some(),
            Provider::Azuracast => self.azuracast.is_some(),
            Provider::Audius | Provider::Archive => true,
        }
    }

    pub fn provider_allowed(&self, provider: Provider) -> bool {
        self.providers.contains(&provider)
    }

    pub fn public_provider_allowed(&self, provider: Provider) -> bool {
        self.public_providers.contains(&provider)
    }
}

#[derive(Clone, Copy, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct Limits {
    pub global_per_minute: u32,
    pub client_per_minute: u32,
    pub auth_per_minute: u32,
}

impl Default for Limits {
    fn default() -> Self {
        Self {
            global_per_minute: 120,
            client_per_minute: 60,
            auth_per_minute: 20,
        }
    }
}

impl Limits {
    pub fn valid(self) -> bool {
        (1..=300).contains(&self.global_per_minute)
            && (1..=self.global_per_minute).contains(&self.client_per_minute)
            && (1..=60).contains(&self.auth_per_minute)
    }
}

#[derive(Clone, Deserialize, Serialize)]
pub struct Device {
    pub label: String,
    pub expires_at: u64,
    pub pair_until: u64,
    pub pair_digest: Option<String>,
}

#[derive(Clone, Deserialize, Serialize)]
#[serde(default)]
pub struct Settings {
    pub enabled: BTreeMap<Provider, bool>,
    pub limits: Limits,
    pub devices: BTreeMap<String, Device>,
    #[serde(skip_serializing_if = "BTreeMap::is_empty")]
    pub public_devices: BTreeMap<String, Device>,
}

impl Default for Settings {
    fn default() -> Self {
        Self {
            enabled: Provider::ALL
                .into_iter()
                .map(|provider| (provider, true))
                .collect(),
            limits: Limits::default(),
            devices: BTreeMap::new(),
            public_devices: BTreeMap::new(),
        }
    }
}

impl Settings {
    pub fn pending_device(&mut self, digest: &str, now: u64) -> Option<(&String, &mut Device)> {
        self.devices
            .iter_mut()
            .chain(self.public_devices.iter_mut())
            .find(|(_, device)| {
                device.pair_until > now
                    && device.expires_at > now
                    && device.pair_digest.as_deref() == Some(digest)
            })
    }

    pub fn enabled(&self, provider: Provider) -> bool {
        self.enabled.get(&provider).copied().unwrap_or(true)
    }

    pub fn active(&self, subject: &str, clock: u64) -> bool {
        subject == auth::AGENT
            || self
                .devices
                .get(subject)
                .or_else(|| self.public_devices.get(subject))
                .is_some_and(|device| device.expires_at > clock && device.pair_digest.is_none())
    }
}

pub struct Store {
    path: PathBuf,
    pub settings: Mutex<Settings>,
}

impl Store {
    pub async fn open(directory: PathBuf) -> io::Result<Self> {
        fs::create_dir_all(&directory).await?;
        let path = directory.join("settings.json");
        let settings: Settings = match fs::read(&path).await {
            Ok(bytes) if bytes.len() <= 128 * 1024 => serde_json::from_slice(&bytes)?,
            Ok(_) => {
                return Err(io::Error::new(
                    io::ErrorKind::InvalidData,
                    "settings.json demasiado grande",
                ))
            }
            Err(error) if error.kind() == io::ErrorKind::NotFound => Settings::default(),
            Err(error) => return Err(error),
        };
        if !settings.limits.valid()
            || settings.devices.len() > 128
            || settings.public_devices.len() > MAX_PUBLIC_DEVICES
        {
            return Err(io::Error::new(
                io::ErrorKind::InvalidData,
                "configuración persistente inválida",
            ));
        }
        Ok(Self {
            path,
            settings: Mutex::new(settings),
        })
    }

    pub async fn change<T>(
        &self,
        update: impl FnOnce(&mut Settings) -> Result<T, StatusCode>,
    ) -> Result<T, StatusCode> {
        let mut current = self.settings.lock().await;
        let mut next = current.clone();
        let result = update(&mut next)?;
        let bytes =
            serde_json::to_vec_pretty(&next).map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?;
        if let Err(error) = write_state_file(&self.path, &bytes) {
            eprintln!("No se pudo guardar la configuración ({:?})", error.kind());
            return Err(StatusCode::SERVICE_UNAVAILABLE);
        }
        *current = next;
        Ok(result)
    }
}

pub(crate) fn write_state_file(path: &Path, bytes: &[u8]) -> io::Result<()> {
    use std::io::Write;
    let temporary = path.with_extension("tmp");
    let mut options = std::fs::OpenOptions::new();
    options.write(true).create(true).truncate(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options.mode(0o600);
    }
    let mut file = options.open(&temporary)?;
    file.write_all(bytes)?;
    file.sync_all()?;
    drop(file);
    std::fs::rename(temporary, path)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn upstream_origin_rejects_userinfo_query_and_insecure_public_url() {
        assert!(parse_url("https://user:pass@example.org", true).is_none());
        assert!(parse_url("https://example.org/?next=http://other", true).is_none());
        assert!(parse_url("http://example.org", false).is_none());
        assert!(parse_url("http://127.0.0.1:5000", false).is_some());
        assert!(parse_url("http://navidrome:4533", true).is_some());
    }

    #[test]
    fn selects_only_supported_providers_and_keeps_the_blank_default() {
        let supported = [Provider::Audius, Provider::Archive];
        let parse = |raw| provider_selection("MW_PUBLIC_PROVIDERS", raw, &supported);
        assert_eq!(parse(None).unwrap(), BTreeSet::from(supported));
        assert_eq!(parse(Some(" ")).unwrap(), BTreeSet::from(supported));
        assert_eq!(
            parse(Some(" audius, audius ")).unwrap(),
            BTreeSet::from([Provider::Audius])
        );
        assert!(parse(Some("none")).unwrap().is_empty());
        assert!(parse(Some("archive,navidrome")).is_err());
        assert!(parse(Some("archive,")).is_err());
    }
}
