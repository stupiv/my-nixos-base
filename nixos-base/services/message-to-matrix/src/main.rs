use axum::body::Bytes;
use axum::extract::{DefaultBodyLimit, State};
use axum::http::{HeaderMap, StatusCode};
use axum::response::IntoResponse;
use axum::routing::{get, post};
use axum::Router;
use hmac::{Hmac, Mac};
use reqwest::{Client, Url};
use serde_json::{json, Value};
use sha1::Sha1;
use std::os::unix::fs::PermissionsExt;
use std::path::PathBuf;
use std::sync::Arc;
use std::time::{Duration, SystemTime, UNIX_EPOCH};
use tokio::net::UnixListener;

type HmacSha1 = Hmac<Sha1>;

const MAX_BODY: usize = 1_048_576;

struct Args {
    socket: PathBuf,
    room_id: String,
    homeserver_url: String,
}

struct Shared {
    args: Args,
    totp_key: Vec<u8>,
    username: String,
    password: String,
    http_client: Client,
}

fn setting(args: &[String], key: &str) -> Result<String, String> {
    args.windows(2)
        .find(|pair| pair[0] == key)
        .filter(|pair| !pair[1].is_empty() && !pair[1].starts_with("--"))
        .map(|pair| pair[1].clone())
        .ok_or_else(|| format!("missing required flag {key}"))
}

fn parse_args() -> Result<Args, String> {
    let args: Vec<String> = std::env::args().skip(1).collect();
    Ok(Args {
        socket: PathBuf::from(setting(&args, "--socket")?),
        room_id: setting(&args, "--room-id")?,
        homeserver_url: setting(&args, "--homeserver-url")?,
    })
}

fn read_credential(name: &str) -> Result<String, String> {
    let dir = std::env::var("CREDENTIALS_DIRECTORY")
        .map_err(|_| "CREDENTIALS_DIRECTORY is not set".to_owned())?;
    let path = PathBuf::from(dir).join(name);
    std::fs::read_to_string(path)
        .map(|value| value.trim().to_owned())
        .map_err(|_| format!("could not read credential {name}"))
}

fn base32_decode(input: &str) -> Option<Vec<u8>> {
    let cleaned: String = input
        .chars()
        .filter(|character| !character.is_whitespace() && *character != '=')
        .map(|character| character.to_ascii_uppercase())
        .collect();
    base32::decode(base32::Alphabet::Rfc4648 { padding: false }, &cleaned)
}

fn hotp(key: &[u8], counter: u64, digits: u32) -> String {
    let mut mac = HmacSha1::new_from_slice(key).expect("HMAC accepts keys of any length");
    mac.update(&counter.to_be_bytes());
    let digest = mac.finalize().into_bytes();
    let offset = (digest[19] & 0x0f) as usize;
    let truncated = u32::from_be_bytes([
        digest[offset],
        digest[offset + 1],
        digest[offset + 2],
        digest[offset + 3],
    ]) & 0x7fffffff;
    let code = truncated % 10u32.pow(digits);
    format!("{:0width$}", code, width = digits as usize)
}

fn totp(key: &[u8], time: u64, step: u64, digits: u32) -> String {
    hotp(key, time / step, digits)
}

fn verify_totp(key: &[u8], code: &str, now: u64) -> bool {
    for skew in [-1i64, 0, 1] {
        let time = now as i64 + skew * 30;
        if time < 0 {
            continue;
        }
        let expected = totp(key, time as u64, 30, 6);
        if constant_time_eq::constant_time_eq(expected.as_bytes(), code.as_bytes()) {
            return true;
        }
    }
    false
}

fn matrix_api_url(homeserver: &str, segments: &[&str]) -> Result<Url, String> {
    let mut url = Url::parse(homeserver.trim().trim_end_matches('/'))
        .map_err(|_| "invalid Matrix homeserver URL".to_owned())?;
    url.path_segments_mut()
        .map_err(|_| "invalid Matrix homeserver URL".to_owned())?
        .pop_if_empty()
        .extend(segments.iter().copied());
    Ok(url)
}

async fn send_matrix_message(shared: &Shared, message: &str) -> Result<String, String> {
    let login_url = matrix_api_url(
        &shared.args.homeserver_url,
        &["_matrix", "client", "v3", "login"],
    )?;
    let login_body = json!({
        "type": "m.login.password",
        "identifier": {
            "type": "m.id.user",
            "user": shared.username.trim()
        },
        "password": shared.password.trim()
    });
    let login_response = shared
        .http_client
        .post(login_url)
        .json(&login_body)
        .send()
        .await
        .map_err(|_| "Matrix login request failed".to_owned())?;
    let login_status = login_response.status();
    if !login_status.is_success() {
        return Err(format!("Matrix login returned HTTP {}", login_status.as_u16()));
    }
    let login_body: Value = login_response
        .json()
        .await
        .map_err(|_| "Matrix login response was invalid JSON".to_owned())?;
    let access_token = login_body
        .get("access_token")
        .and_then(Value::as_str)
        .filter(|token| !token.is_empty())
        .ok_or_else(|| "Matrix login response had no access token".to_owned())?;

    let transaction_id = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_nanos()
        .to_string();
    let send_url = matrix_api_url(
        &shared.args.homeserver_url,
        &[
            "_matrix",
            "client",
            "v3",
            "rooms",
            &shared.args.room_id,
            "send",
            "m.room.message",
            &transaction_id,
        ],
    )?;
    let send_body = json!({"msgtype": "m.text", "body": message});
    let send_response = shared
        .http_client
        .put(send_url)
        .bearer_auth(access_token)
        .json(&send_body)
        .send()
        .await
        .map_err(|_| "Matrix message request failed".to_owned())?;
    let send_status = send_response.status();
    if !send_status.is_success() {
        return Err(format!("Matrix message returned HTTP {}", send_status.as_u16()));
    }
    let send_body: Value = send_response
        .json()
        .await
        .map_err(|_| "Matrix message response was invalid JSON".to_owned())?;
    send_body
        .get("event_id")
        .and_then(Value::as_str)
        .filter(|event_id| !event_id.is_empty())
        .map(str::to_owned)
        .ok_or_else(|| "Matrix message response had no event ID".to_owned())
}

async fn healthz() -> &'static str {
    "ok"
}

async fn send(
    State(shared): State<Arc<Shared>>,
    headers: HeaderMap,
    body: Bytes,
) -> impl IntoResponse {
    let code = headers
        .get("x-totp-code")
        .and_then(|value| value.to_str().ok())
        .unwrap_or_default();
    let now = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs();
    if shared.totp_key.is_empty() || !verify_totp(&shared.totp_key, code.trim(), now) {
        return (StatusCode::UNAUTHORIZED, "invalid totp code").into_response();
    }

    let message = String::from_utf8_lossy(&body).trim().to_owned();
    if message.is_empty() {
        return (StatusCode::BAD_REQUEST, "empty message").into_response();
    }

    match send_matrix_message(&shared, &message).await {
        Ok(event_id) => (StatusCode::OK, event_id).into_response(),
        Err(error) => {
            eprintln!("Matrix message delivery failed: {error}");
            (StatusCode::BAD_GATEWAY, "failed to send Matrix message").into_response()
        }
    }
}

async fn run() -> Result<(), String> {
    let args = parse_args()?;
    let totp_secret = read_credential("totp-secret")?;
    let username = read_credential("matrix-username")?;
    let password = read_credential("matrix-password")?;
    let totp_key = base32_decode(&totp_secret)
        .filter(|key| !key.is_empty())
        .ok_or_else(|| "totp-secret credential is empty or not valid base32".to_owned())?;
    let http_client = Client::builder()
        .timeout(Duration::from_secs(30))
        .build()
        .map_err(|_| "could not initialize the HTTP client".to_owned())?;

    if args.socket.exists() {
        std::fs::remove_file(&args.socket)
            .map_err(|_| format!("could not remove stale socket {}", args.socket.display()))?;
    }
    let listener = UnixListener::bind(&args.socket)
        .map_err(|_| format!("could not bind socket {}", args.socket.display()))?;
    std::fs::set_permissions(&args.socket, std::fs::Permissions::from_mode(0o770))
        .map_err(|_| format!("could not set socket permissions {}", args.socket.display()))?;

    let shared = Arc::new(Shared {
        args,
        totp_key,
        username,
        password,
        http_client,
    });
    let app = Router::new()
        .route("/healthz", get(healthz))
        .route("/send", post(send))
        .layer(DefaultBodyLimit::max(MAX_BODY))
        .with_state(shared);
    axum::serve(listener, app)
        .await
        .map_err(|_| "Matrix message server stopped unexpectedly".to_owned())
}

#[tokio::main]
async fn main() {
    if let Err(error) = run().await {
        eprintln!("{error}");
        std::process::exit(1);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn hotp_matches_rfc6238_vectors() {
        let key = b"12345678901234567890";
        assert_eq!(hotp(key, 1, 8), "94287082");
        assert_eq!(hotp(key, 37037036, 8), "07081804");
        assert_eq!(hotp(key, 37037037, 8), "14050471");
        assert_eq!(hotp(key, 41152263, 8), "89005924");
        assert_eq!(hotp(key, 66666666, 8), "69279037");
    }

    #[test]
    fn base32_round_trip_and_known_vector() {
        let decoded = base32_decode("JBSWY3DPEHPK3PXP").unwrap();
        assert_eq!(decoded, b"Hello!\xde\xad\xbe\xef");
    }

    #[test]
    fn totp_matches_computed_vectors() {
        let secret: &[u8] = b"Hello!\xde\xad\xbe\xef";
        assert_eq!(totp(secret, 0, 30, 6), "282760");
        assert_eq!(totp(secret, 30, 30, 6), "996554");
        assert_eq!(totp(secret, 1700000000, 30, 6), "324550");
    }

    #[test]
    fn verify_totp_accepts_adjacent_steps_and_rejects_wrong_code() {
        let secret: &[u8] = b"Hello!\xde\xad\xbe\xef";
        assert!(verify_totp(secret, "282760", 0));
        assert!(verify_totp(secret, "996554", 60));
        assert!(!verify_totp(secret, "000000", 60));
    }

    #[test]
    fn matrix_api_url_encodes_room_id_as_a_path_segment() {
        let url = matrix_api_url(
            "https://matrix.example.org/base/",
            &[
                "_matrix",
                "client",
                "v3",
                "rooms",
                "!abc:example.org/part%",
                "send",
                "m.room.message",
                "123",
            ],
        )
        .unwrap();
        assert_eq!(
            url.path(),
            "/base/_matrix/client/v3/rooms/!abc:example.org%2Fpart%25/send/m.room.message/123"
        );
    }

    #[test]
    fn setting_requires_a_value() {
        assert!(setting(&[], "--socket").is_err());
        assert!(setting(&["--socket".into()], "--socket").is_err());
        assert!(setting(
            &["--socket".into(), "--room-id".into()],
            "--socket"
        )
        .is_err());
    }
}
