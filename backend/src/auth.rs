use axum::http::{HeaderMap, StatusCode};
use hmac::{Hmac, Mac};
use sha2::{Digest, Sha256};
use std::{
    collections::HashMap,
    sync::Mutex,
    time::{SystemTime, UNIX_EPOCH},
};

type HmacSha256 = Hmac<Sha256>;
pub const CATALOG_TTL: u64 = 900;
pub const PAIR_TTL: u64 = 5 * 60;
pub const DEVICE_TTL: u64 = 4 * 60 * 60;
pub const MEDIA_TTL: u64 = 900;
pub const AGENT: &str = "agent";

pub fn now() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .expect("reloj anterior a Unix")
        .as_secs()
}

fn mac(key: &str, payload: &[u8]) -> HmacSha256 {
    let mut mac =
        HmacSha256::new_from_slice(key.as_bytes()).expect("HMAC admite cualquier longitud");
    mac.update(payload);
    mac
}

pub fn analytics_tag(key: &str, day: u64, uid: &str) -> String {
    let hash = mac(key, format!("mw-music/analytics/{day}/{uid}").as_bytes())
        .finalize()
        .into_bytes();
    hex::encode(&hash[..16])
}

pub fn valid_secret(secret: &str) -> bool {
    (32..=256).contains(&secret.len()) && secret.bytes().all(|b| b.is_ascii_graphic())
}

pub fn matches_secret(expected: Option<&str>, actual: &str) -> bool {
    expected.is_some_and(|key| {
        valid_secret(actual)
            && mac(key, b"mw-music/credential")
                .verify_slice(&mac(actual, b"mw-music/credential").finalize().into_bytes())
                .is_ok()
    })
}

pub fn bearer(headers: &HeaderMap) -> Option<&str> {
    let (scheme, value) = headers
        .get("authorization")?
        .to_str()
        .ok()?
        .split_once(' ')?;
    scheme.eq_ignore_ascii_case("Bearer").then_some(value)
}

pub fn hex_id(value: &str, length: usize) -> bool {
    value.len() == length && value.bytes().all(|b| b.is_ascii_hexdigit())
}

pub fn random_hex<const N: usize>() -> Result<String, StatusCode> {
    let mut bytes = [0; N];
    getrandom::getrandom(&mut bytes).map_err(|_| StatusCode::SERVICE_UNAVAILABLE)?;
    Ok(hex::encode(bytes))
}

pub fn digest(code: &str) -> String {
    hex::encode(Sha256::digest(code.as_bytes()))
}

pub fn sign(key: &str, subject: &str, scope: &str, expires: u64) -> String {
    let payload = format!("v1:{expires}:{subject}:{scope}");
    format!(
        "{payload}.{}",
        hex::encode(mac(key, payload.as_bytes()).finalize().into_bytes())
    )
}

pub fn verify<'a>(
    key: &str,
    token: &'a str,
    scope: &str,
    clock: u64,
) -> Result<(&'a str, u64), StatusCode> {
    let invalid = StatusCode::UNAUTHORIZED;
    if token.len() > 300 {
        return Err(invalid);
    }
    let (payload, signature) = token.rsplit_once('.').ok_or(invalid)?;
    let mut fields = payload.splitn(4, ':');
    if fields.next() != Some("v1") {
        return Err(invalid);
    }
    let expires = fields
        .next()
        .and_then(|field| field.parse::<u64>().ok())
        .filter(|expires| *expires > clock)
        .ok_or(invalid)?;
    let subject = fields.next().ok_or(invalid)?;
    if fields.next() != Some(scope) || (subject != AGENT && !hex_id(subject, 32)) {
        return Err(invalid);
    }
    let mut signature_bytes = [0; 32];
    hex::decode_to_slice(signature, &mut signature_bytes).map_err(|_| invalid)?;
    mac(key, payload.as_bytes())
        .verify_slice(&signature_bytes)
        .map_err(|_| invalid)?;
    Ok((subject, expires))
}

#[derive(Default)]
pub struct Quota(Mutex<Window>);

#[derive(Default)]
struct Window {
    minute: u64,
    total: u32,
    individual: HashMap<String, u32>,
}

impl Quota {
    pub fn check(
        &self,
        subject: Option<&str>,
        individual_limit: u32,
        global_limit: u32,
    ) -> Result<(), StatusCode> {
        self.at(subject, individual_limit, global_limit, now() / 60)
    }

    fn at(
        &self,
        subject: Option<&str>,
        individual_limit: u32,
        global_limit: u32,
        minute: u64,
    ) -> Result<(), StatusCode> {
        let mut window = self.0.lock().map_err(|_| StatusCode::SERVICE_UNAVAILABLE)?;
        if minute > window.minute {
            *window = Window {
                minute,
                ..Window::default()
            };
        }
        let limited = subject
            .and_then(|subject| window.individual.get(subject))
            .is_some_and(|count| *count >= individual_limit);
        if window.total >= global_limit || limited {
            return Err(StatusCode::TOO_MANY_REQUESTS);
        }
        if let Some(subject) = subject {
            if let Some(count) = window.individual.get_mut(subject) {
                *count += 1;
            } else {
                window.individual.insert(subject.to_owned(), 1);
            }
        }
        window.total += 1;
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    const KEY: &str = "test-only-key-0123456789-abcdefgh";

    #[test]
    fn token_scope_expiry_and_signature() {
        let token = sign(KEY, AGENT, "catalog", 200);
        assert_eq!(verify(KEY, &token, "catalog", 199), Ok((AGENT, 200)));
        assert!(verify(KEY, &token, "catalog", 200).is_err());
        assert!(verify(KEY, &token, "stream:123", 100).is_err());
        assert!(verify(KEY, &token.replace("200:", "300:"), "catalog", 100).is_err());
        let stream = sign(KEY, AGENT, "stream:123", 200);
        assert!(verify(KEY, &stream, "stream:123", 100).is_ok());
        assert!(verify(KEY, &stream, "stream:124", 100).is_err());
        assert!(verify(KEY, &stream, "cover:123", 100).is_err());
    }

    #[test]
    fn quota_enforced_individually_and_globally() {
        let quota = Quota::default();
        assert!(quota.at(Some("a"), 1, 2, 1).is_ok());
        assert!(quota.at(Some("a"), 1, 2, 1).is_err());
        assert!(quota.at(Some("b"), 1, 2, 1).is_ok());
        assert!(quota.at(Some("c"), 1, 2, 1).is_err());
        assert!(quota.at(Some("a"), 1, 2, 2).is_ok());
    }

    #[test]
    fn weak_secret_rejected() {
        assert!(!valid_secret("short"));
        assert!(!matches_secret(Some(KEY), "short"));
        assert!(matches_secret(Some(KEY), KEY));
    }
}
