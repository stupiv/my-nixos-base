use axum::body::Bytes;
use axum::extract::{DefaultBodyLimit, State};
use axum::http::{header, HeaderMap, Method, StatusCode};
use axum::response::{IntoResponse, Response};
use axum::routing::{get, post};
use axum::Router;
use hmac::{Hmac, KeyInit, Mac};
use reqwest::{Client, Url};
use serde_json::{json, Map, Value};
use sha1::Sha1;
use std::collections::HashSet;
use std::fs::{self, OpenOptions};
use std::io::Write;
use std::net::IpAddr;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Arc;
use std::time::{Duration, SystemTime, UNIX_EPOCH};
use tokio::net::UnixListener;
use tokio::sync::{Mutex, Notify};

type HmacSha1 = Hmac<Sha1>;

const MAX_BODY: usize = 1_048_576;
const MAX_QUEUED_EVENTS: usize = 1_024;
const MAX_QUEUED_BYTES: u64 = 64 * 1_024 * 1_024;
const MAX_QUEUE_ATTEMPTS: u32 = 12;
const MAX_ERROR_DETAIL_CHARS: usize = 1_200;
const MAX_ERROR_BODY_BYTES: usize = 16 * 1_024;
const MAX_FIRST_NAME_CHARS: usize = 140;
const MAX_CREATE_CONFLICT_LOOKUPS: usize = 4;
static QUEUE_SEQUENCE: AtomicU64 = AtomicU64::new(0);

#[derive(Clone)]
pub struct Settings {
    pancake_page_id: PathBuf,
    pancake_page_access_token: PathBuf,
    frappe_api_key: PathBuf,
    frappe_api_secret: PathBuf,
    pancake_url: String,
    frappe_url: String,
    doctype: String,
    external_id_field: String,
    date_received_field: String,
    lead_source: String,
    duplicate_older_than: Option<Duration>,
    socket_path: PathBuf,
    state_dir: PathBuf,
    webhook_allowed_ips: Vec<String>,
    matrix_socket_path: PathBuf,
    matrix_totp_secret: PathBuf,
    instance: String,
}

impl Settings {
    pub fn instance(&self) -> &str {
        &self.instance
    }

    pub fn matrix_socket_path(&self) -> &Path {
        &self.matrix_socket_path
    }

    pub fn matrix_totp_secret(&self) -> &Path {
        &self.matrix_totp_secret
    }
}

#[derive(Clone)]
pub struct Credentials {
    pancake_page_id: String,
    pancake_page_access_token: String,
    frappe_api_key: String,
    frappe_api_secret: String,
}

#[derive(Clone)]
pub struct MatrixNotifier {
    client: Client,
    totp_key: Vec<u8>,
    instance: String,
}

#[derive(Clone)]
struct AppState {
    settings: Settings,
    queue_lock: Arc<Mutex<()>>,
    queue_notify: Arc<Notify>,
}

pub fn setting(args: &[String], key: &str) -> Result<String, String> {
    args.windows(2)
        .find(|pair| pair[0] == key)
        .filter(|pair| !pair[1].is_empty() && !pair[1].starts_with("--"))
        .map(|pair| pair[1].clone())
        .ok_or_else(|| format!("missing required flag {key}"))
}

fn read_credential(path: &Path, name: &str) -> Result<String, String> {
    let value = fs::read_to_string(path)
        .map_err(|_| format!("could not read credential {name}"))?;
    let value = value.trim().to_owned();
    if value.is_empty() {
        return Err(format!("missing credential {name}"));
    }
    Ok(value)
}

pub fn read_credentials(settings: &Settings) -> Result<Credentials, String> {
    Ok(Credentials {
        pancake_page_id: read_credential(&settings.pancake_page_id, "pancake_page_id")?,
        pancake_page_access_token: read_credential(
            &settings.pancake_page_access_token,
            "pancake_page_access_token",
        )?,
        frappe_api_key: read_credential(&settings.frappe_api_key, "frappe_api_key")?,
        frappe_api_secret: read_credential(&settings.frappe_api_secret, "frappe_api_secret")?,
    })
}

fn base32_decode(input: &str) -> Option<Vec<u8>> {
    let cleaned: String = input
        .chars()
        .filter(|character| !character.is_whitespace() && *character != '=')
        .map(|character| character.to_ascii_uppercase())
        .collect();
    data_encoding::BASE32_NOPAD.decode(cleaned.as_bytes()).ok()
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

pub fn now_seconds() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs()
}

impl MatrixNotifier {
    pub fn new(socket_path: &Path, secret_path: &Path, instance: String) -> Result<Self, String> {
        let secret = fs::read_to_string(secret_path)
            .map_err(|_| "could not read the Matrix TOTP credential".to_owned())?;
        let totp_key = base32_decode(secret.trim())
            .filter(|key| !key.is_empty())
            .ok_or_else(|| "Matrix TOTP credential is empty or not valid base32".to_owned())?;
        let client = Client::builder()
            .unix_socket(socket_path)
            .timeout(Duration::from_secs(10))
            .build()
            .map_err(|_| "could not initialize the Matrix socket client".to_owned())?;
        Ok(Self {
            client,
            totp_key,
            instance,
        })
    }

    async fn send(&self, message: &str) -> Result<(), String> {
        let code = totp(&self.totp_key, now_seconds(), 30, 6);
        let response = self
            .client
            .post("http://localhost/send")
            .header("X-Totp-Code", code)
            .body(message.to_owned())
            .send()
            .await
            .map_err(|_| "could not reach message-to-matrix".to_owned())?;
        if !response.status().is_success() {
            return Err(format!(
                "message-to-matrix returned HTTP {}",
                response.status().as_u16()
            ));
        }
        Ok(())
    }

    pub async fn report(&self, operation: &str, error: &str) {
        let message = format!(
            "Pancake to Frappe CRM v16 synchronization failed\nInstance: {}\nOperation: {operation}\nDetails: {error}",
            self.instance
        );
        eprintln!("{message}");
        if let Err(notification_error) = self.send(&message).await {
            eprintln!("Matrix error notification failed: {notification_error}");
        }
    }
}

const MAX_HTTP_ATTEMPTS: usize = 4;

fn retryable_method(method: &Method) -> bool {
    method == Method::GET || method == Method::PUT
}

fn retryable_status(status: StatusCode) -> bool {
    status == StatusCode::REQUEST_TIMEOUT
        || status == StatusCode::TOO_MANY_REQUESTS
        || status.is_server_error()
}

fn request_retry_delay(retry_after: Option<&str>, attempt: usize) -> Duration {
    if let Some(seconds) = retry_after.and_then(|value| value.trim().parse::<u64>().ok()) {
        return Duration::from_secs(seconds.min(300));
    }

    let base_ms = 250u64.saturating_mul(1u64 << attempt.min(5)).min(8_000);
    let jitter_range = base_ms / 2;
    let jitter = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_nanos() as u64
        % (jitter_range + 1);
    Duration::from_millis(base_ms / 2 + jitter)
}

fn request_context(method: &Method, request_url: &str) -> String {
    let Ok(mut url) = Url::parse(request_url) else {
        return format!("{method} remote endpoint");
    };
    let _ = url.set_username("");
    let _ = url.set_password(None);
    url.set_query(None);
    url.set_fragment(None);
    format!("{method} {url}")
}

fn compact_response_error(
    body: &[u8],
    request_url: &str,
    auth: Option<&str>,
) -> Option<String> {
    let body_truncated = body.len() > MAX_ERROR_BODY_BYTES;
    let body = &body[..body.len().min(MAX_ERROR_BODY_BYTES)];
    let mut detail = String::from_utf8_lossy(body).trim().to_owned();
    if let Some(auth) = auth.filter(|auth| !auth.is_empty()) {
        let credentials = auth.strip_prefix("token ").unwrap_or(auth);
        for secret in credentials.split(':').filter(|secret| !secret.is_empty()) {
            detail = detail.replace(secret, "[redacted]");
        }
    }
    if let Ok(url) = Url::parse(request_url) {
        for (name, value) in url.query_pairs() {
            let name = name.to_ascii_lowercase();
            if (name.contains("token")
                || name.contains("secret")
                || name == "password"
                || name == "api_key")
                && !value.is_empty()
            {
                detail = detail.replace(value.as_ref(), "[redacted]");
            }
        }
    }
    let detail = detail.split_whitespace().collect::<Vec<_>>().join(" ");
    if detail.is_empty() {
        return None;
    }
    let mut shortened = detail.chars().take(MAX_ERROR_DETAIL_CHARS).collect::<String>();
    if detail.chars().count() > MAX_ERROR_DETAIL_CHARS {
        shortened.push_str(" …[truncated]");
    } else if body_truncated {
        shortened.push_str(" …[response body capped at 16384 bytes]");
    }
    Some(shortened)
}

async fn read_error_body(
    response: &mut reqwest::Response,
) -> Result<(Vec<u8>, bool), reqwest::Error> {
    let mut body = Vec::with_capacity(MAX_ERROR_BODY_BYTES);
    loop {
        let Some(chunk) = response.chunk().await? else {
            return Ok((body, false));
        };
        let remaining = MAX_ERROR_BODY_BYTES + 1 - body.len();
        let length = chunk.len().min(remaining);
        body.extend_from_slice(&chunk[..length]);
        if body.len() > MAX_ERROR_BODY_BYTES {
            body.truncate(MAX_ERROR_BODY_BYTES);
            return Ok((body, true));
        }
    }
}

async fn send_request(
    client: &Client,
    method: Method,
    url: &str,
    auth: Option<&str>,
    body: Option<&Value>,
) -> Result<Vec<u8>, String> {
    let context = request_context(&method, url);
    let encoded_body = body
        .map(serde_json::to_vec)
        .transpose()
        .map_err(|error| format!("{context}: could not encode a JSON request body: {error}"))?;
    let attempts = if retryable_method(&method) {
        MAX_HTTP_ATTEMPTS
    } else {
        1
    };

    for attempt in 0..attempts {
        let mut request = client
            .request(method.clone(), url)
            .header(header::ACCEPT, "application/json");
        if let Some(auth) = auth {
            request = request.header(header::AUTHORIZATION, auth);
        }
        if let Some(body) = &encoded_body {
            request = request
                .header(header::CONTENT_TYPE, "application/json")
                .body(body.clone());
        }

        match request.send().await {
            Ok(mut response) => {
                let status = response.status();
                if status.is_success() {
                    match response.bytes().await {
                        Ok(body) => return Ok(body.to_vec()),
                        Err(_) if attempt + 1 < attempts => {
                            tokio::time::sleep(request_retry_delay(None, attempt)).await;
                        }
                        Err(error) => {
                            return Err(format!(
                                "{context} could not read the successful HTTP {} response after {} attempt(s): {}",
                                status.as_u16(),
                                attempt + 1,
                                error.without_url()
                            ));
                        }
                    }
                } else {
                    let retry_after = response
                        .headers()
                        .get(header::RETRY_AFTER)
                        .and_then(|value| value.to_str().ok())
                        .map(str::to_owned);
                    let (response_body, response_body_truncated) =
                        match read_error_body(&mut response).await {
                            Ok(body) => body,
                            Err(_) if retryable_status(status) && attempt + 1 < attempts => {
                                tokio::time::sleep(request_retry_delay(retry_after.as_deref(), attempt)).await;
                                continue;
                            }
                            Err(error) => {
                                return Err(format!(
                                    "{context} returned HTTP {} but its error response body could not be read after {} attempt(s): {}",
                                    status.as_u16(),
                                    attempt + 1,
                                    error.without_url()
                                ));
                            }
                        };
                    let details = compact_response_error(&response_body, url, auth)
                        .map(|details| {
                            let capped = if response_body_truncated {
                                " …[response body capped at 16384 bytes]"
                            } else {
                                ""
                            };
                            format!("; response body: {details}{capped}")
                        })
                        .unwrap_or_default();
                    if retryable_status(status) && attempt + 1 < attempts {
                        tokio::time::sleep(request_retry_delay(retry_after.as_deref(), attempt)).await;
                    } else {
                        return Err(format!(
                            "{context} failed with HTTP {} after {} attempt(s){details}",
                            status.as_u16(),
                            attempt + 1
                        ));
                    }
                }
            }
            Err(_) if attempt + 1 < attempts => {
                tokio::time::sleep(request_retry_delay(None, attempt)).await;
            }
            Err(error) => {
                return Err(format!(
                    "{context} transport failed after {} attempt(s): {}",
                    attempt + 1,
                    error.without_url()
                ));
            }
        }
    }

    Err(format!("{context} failed after retries"))
}

fn parse_json_response(
    body: &[u8],
    request_url: &str,
    auth: Option<&str>,
) -> Result<Value, String> {
    serde_json::from_slice(body).map_err(|_| {
        let details = compact_response_error(body, request_url, auth)
            .map(|details| format!("; response body: {details}"))
            .unwrap_or_default();
        format!("remote response was invalid JSON{details}")
    })
}

fn json_path<'a>(mut value: &'a Value, path: &[&str]) -> Option<&'a Value> {
    for component in path {
        value = if let Some(array) = value.as_array() {
            array.get(component.parse::<usize>().ok()?)?
        } else {
            value.get(*component)?
        };
    }
    Some(value)
}

fn value_string(value: &Value) -> Option<String> {
    match value {
        Value::String(value) if !value.trim().is_empty() => Some(value.to_owned()),
        Value::Number(value) => Some(value.to_string()),
        _ => None,
    }
}

fn first_string(record: &Value, paths: &[&[&str]]) -> Option<String> {
    paths
        .iter()
        .find_map(|path| json_path(record, path).and_then(value_string))
}

fn conversation_id(record: &Value) -> Option<String> {
    first_string(
        record,
        &[
            &["id"],
            &["conversation_id"],
            &["conversation", "id"],
            &["data", "conversation", "id"],
            &["data", "id"],
        ],
    )
}

fn pancake_customer_id(record: &Value) -> Option<String> {
    first_string(record, &[&["customer_id"]]).filter(|id| id != "null")
}

fn pancake_phone_number(record: &Value) -> Option<String> {
    first_string(
        record,
        &[
            &["page_customer", "phone_number"],
            &["customer", "phone_number"],
            &["customer", "phone"],
            &["phone"],
        ],
    )
    .or_else(|| {
        record
            .get("recent_phone_numbers")?
            .as_array()?
            .iter()
            .find_map(|phone| phone.get("phone_number").and_then(value_string))
    })
}

fn record_context(record: &Value) -> String {
    format!(
        "conversation_id={}, customer_id={}",
        conversation_id(record).as_deref().unwrap_or("unknown"),
        pancake_customer_id(record).as_deref().unwrap_or("missing")
    )
}

fn frappe_date(value: &str) -> Option<String> {
    let value = value.trim().trim_end_matches('Z').trim();
    let (date, _) = value.split_once(['T', ' ']).unwrap_or((value, ""));
    let mut date_parts = date.trim().split('-');
    let (year, month, day) = (date_parts.next()?, date_parts.next()?, date_parts.next()?);
    if date_parts.next().is_some()
        || !date.chars().filter(|character| *character != '-').all(|character| character.is_ascii_digit())
    {
        return None;
    }
    let (year, month, day): (u32, u32, u32) = (year.parse().ok()?, month.parse().ok()?, day.parse().ok()?);
    if year > 9999 || !(1..=12).contains(&month) || !(1..=31).contains(&day) {
        return None;
    }
    Some(format!("{year:04}-{month:02}-{day:02}"))
}

fn duplicate_duration(args: &[String]) -> Result<Option<Duration>, String> {
    if !args.iter().any(|arg| arg == "--duplicate-older-than") {
        return Ok(None);
    }
    let value = setting(args, "--duplicate-older-than")?;
    parse_duration(&value)
        .map(Duration::from_secs)
        .map(Some)
        .ok_or_else(|| format!("invalid --duplicate-older-than duration {value}"))
}

fn parse_duration(value: &str) -> Option<u64> {
    let value = value.trim();
    let split = value.find(|character: char| !character.is_ascii_digit())?;
    let (amount, unit) = value.split_at(split);
    let amount: u64 = amount.parse().ok()?;
    let seconds = match unit {
        "s" => 1,
        "min" => 60,
        "h" => 3_600,
        "d" => 86_400,
        "w" => 604_800,
        _ => return None,
    };
    amount.checked_mul(seconds)
}

fn system_date(expression: &str) -> Result<String, String> {
    let output = Command::new("date")
        .args(["-u", "-d", expression, "+%Y-%m-%d"])
        .output()
        .map_err(|_| "could not run date".to_owned())?;
    if !output.status.success() {
        return Err(format!("date rejected the duplicate cutoff expression {expression}"));
    }
    let date = String::from_utf8_lossy(&output.stdout).trim().to_owned();
    frappe_date(&date).ok_or_else(|| format!("date returned an invalid duplicate cutoff {date}"))
}

fn duplicate_cutoff(older_than: Duration) -> Result<String, String> {
    system_date(&format!("-{} seconds", older_than.as_secs()))
}

fn pancake_date_received(record: &Value) -> Option<String> {
    first_string(record, &[&["inserted_at"], &["message", "inserted_at"]])
        .and_then(|value| frappe_date(&value))
}

fn insert_date_received(
    settings: &Settings,
    record: &Value,
    current: Option<&str>,
    payload: &mut Map<String, Value>,
) {
    let Some(received) = pancake_date_received(record) else {
        return;
    };
    let current = current.and_then(frappe_date);
    if current.map_or(true, |current| received < current) {
        payload.insert(settings.date_received_field.clone(), Value::String(received));
    }
}

fn should_duplicate(cutoff: &str, received: Option<&str>) -> bool {
    received
        .and_then(frappe_date)
        .is_some_and(|received| received.as_str() < cutoff)
}

fn pancake_url(
    settings: &Settings,
    credentials: &Credentials,
    since: u64,
    until: u64,
    last_conversation_id: &str,
) -> Result<Url, String> {
    let mut url = url_with_path_segments(
        &settings.pancake_url,
        &["pages", &credentials.pancake_page_id, "conversations"],
    )
    .map_err(|_| "invalid Pancake API URL".to_owned())?;
    {
        let mut query = url.query_pairs_mut();
        query.append_pair("since", &since.to_string());
        query.append_pair("until", &until.to_string());
        query.append_pair("order_by", "updated_at");
        if !last_conversation_id.is_empty() {
            query.append_pair("last_conversation_id", last_conversation_id);
        }
        query.append_pair("page_access_token", &credentials.pancake_page_access_token);
    }
    Ok(url)
}

fn url_with_path_segments(base: &str, segments: &[&str]) -> Result<Url, String> {
    let mut url = Url::parse(base.trim_end_matches('/'))
        .map_err(|_| "invalid base URL".to_owned())?;
    url.path_segments_mut()
        .map_err(|_| "base URL cannot contain path segments".to_owned())?
        .pop_if_empty()
        .extend(segments.iter().copied());
    Ok(url)
}

fn frappe_configuration_error(settings: &Settings, error: String) -> String {
    let details = error.to_ascii_lowercase();
    let lead_source = settings.lead_source.to_ascii_lowercase();
    if settings.duplicate_older_than.is_some()
        && details.contains("uniquevalidationerror")
        && details.contains(settings.external_id_field.to_ascii_lowercase().as_str())
    {
        return format!(
            "{error}\nFrappe setup required: configured CRM Lead field {:?} rejected a duplicate customer ID. Lookups exclude Leads older than duplicate-older-than; set duplicate-older-than to null to disable age filtering and update existing Leads. Creating another Lead with the same customer ID requires a non-unique external-ID field. Verify the existing Leads, their dates received, and the integration account's read permissions before changing uniqueness.",
            settings.external_id_field
        );
    }

    if details.contains("linkvalidationerror")
        && details.contains("could not find source:")
        && details.contains(lead_source.as_str())
    {
        return format!(
            "{error}\nFrappe setup required: CRM Lead Source {:?} does not exist. Ask a Frappe administrator to create that record in the CRM Lead Source DocType. Set myOpt.pancake-to-frappe-crm-v16.<instance>.lead-source to its exact record name.",
            settings.lead_source
        );
    }

    let field_error = [
        "unknown column",
        "unknown field",
        "invalid fieldname",
        "field not permitted in query",
        "field not found",
        "no such column",
        "you do not have permission to access field",
    ]
    .iter()
    .any(|marker| details.contains(*marker));

    if field_error {
        for (option, field, requirement) in [
            (
                "external-id-field",
                settings.external_id_field.as_str(),
                "It must exist on CRM Lead and be readable and writable by the integration account.",
            ),
            (
                "date-received-field",
                settings.date_received_field.as_str(),
                "It must exist on CRM Lead, be a Date field, and be readable and writable by the integration account.",
            ),
        ] {
            let field_name = field.to_ascii_lowercase();
            if details.contains(field_name.as_str()) {
                return format!(
                    "{error}\nFrappe setup required: configured CRM Lead field {:?} ({option}) was rejected. Ask a Frappe administrator to verify the field and its permissions. {requirement}",
                    field
                );
            }
        }
    }

    error
}

async fn find_frappe_record(
    settings: &Settings,
    client: &Client,
    frappe_auth: &str,
    id: &str,
) -> Result<Option<(String, Option<String>)>, String> {
    let filters = json!([[settings.external_id_field, "=", id]]);
    let filters = serde_json::to_string(&filters)
        .map_err(|_| "could not encode the Frappe filter".to_owned())?;
    let fields = serde_json::to_string(&json!(["name", settings.date_received_field]))
        .map_err(|_| "could not encode the Frappe fields".to_owned())?;
    let mut url = url_with_path_segments(
        &settings.frappe_url,
        &["api", "resource", &settings.doctype],
    )
    .map_err(|_| "invalid Frappe CRM URL".to_owned())?;
    url.query_pairs_mut()
        .append_pair("filters", &filters)
        .append_pair("fields", &fields)
        .append_pair("limit_page_length", "2");
    let response = send_request(client, Method::GET, url.as_str(), Some(frappe_auth), None)
        .await
        .map_err(|error| frappe_configuration_error(settings, error))?;
    let response = parse_json_response(&response, url.as_str(), Some(frappe_auth))
        .map_err(|error| format!("Frappe CRM lookup for customer {id}: {error}"))?;
    let records = response
        .get("data")
        .and_then(Value::as_array)
        .ok_or_else(|| {
            format!("Frappe CRM lookup for customer {id} did not contain a data array")
        })?;
    let cutoff = settings.duplicate_older_than.map(duplicate_cutoff).transpose()?;
    let records = records
        .iter()
        .filter(|record| {
            cutoff.as_deref().map_or(true, |cutoff| {
                !should_duplicate(
                    cutoff,
                    record
                        .get(settings.date_received_field.as_str())
                        .and_then(value_string)
                        .as_deref(),
                )
            })
        })
        .collect::<Vec<_>>();
    if records.len() > 1 {
        return Err(format!(
            "multiple {} records use {} value {}",
            settings.doctype, settings.external_id_field, id
        ));
    }
    Ok(records.first().and_then(|record| {
        record
            .get("name")
            .and_then(value_string)
            .map(|name| {
                (
                    name,
                    record
                        .get(settings.date_received_field.as_str())
                        .and_then(value_string),
                )
            })
    }))
}

async fn sync_record(
    settings: &Settings,
    credentials: &Credentials,
    client: &Client,
    record: &Value,
) -> Result<String, String> {
    let customer_id = pancake_customer_id(record)
        .ok_or_else(|| "Pancake conversation has no customer ID".to_owned())?;
    let Some(mobile) = pancake_phone_number(record) else {
        return Ok(customer_id);
    };
    let frappe_auth = format!(
        "token {}:{}",
        credentials.frappe_api_key, credentials.frappe_api_secret
    );
    let existing = find_frappe_record(settings, client, &frappe_auth, &customer_id).await?;

    let first_name = first_string(
        record,
        &[
            &["page_customer", "name"],
            &["customer", "name"],
            &["customer_name"],
            &["from", "name"],
            &["message", "from", "name"],
        ],
    )
    .unwrap_or_else(|| "Pancake contact".to_owned())
    .chars()
    .take(MAX_FIRST_NAME_CHARS)
    .collect::<String>();
    let email = first_string(
        record,
        &[
            &["page_customer", "email"],
            &["customer", "email"],
            &["email"],
        ],
    );
    let mut payload = Map::new();
    payload.insert(
        settings.external_id_field.clone(),
        Value::String(customer_id.clone()),
    );
    payload.insert("first_name".to_owned(), Value::String(first_name));
    if let Some(email) = email {
        payload.insert("email".to_owned(), Value::String(email));
    }
    payload.insert("mobile_no".to_owned(), Value::String(mobile));
    payload.insert(
        "source".to_owned(),
        Value::String(settings.lead_source.clone()),
    );
    insert_date_received(
        settings,
        record,
        existing.as_ref().and_then(|(_, received)| received.as_deref()),
        &mut payload,
    );

    if let Some((name, _)) = existing {
        let endpoint = url_with_path_segments(
            &settings.frappe_url,
            &["api", "resource", &settings.doctype, &name],
        )
        .map_err(|_| "invalid Frappe CRM URL".to_owned())?;
        send_request(
            client,
            Method::PUT,
            endpoint.as_str(),
            Some(&frappe_auth),
            Some(&Value::Object(payload)),
        )
        .await
        .map_err(|error| frappe_configuration_error(settings, error))?;
    } else {
        let endpoint = url_with_path_segments(
            &settings.frappe_url,
            &["api", "resource", &settings.doctype],
        )
        .map_err(|_| "invalid Frappe CRM URL".to_owned())?;
        match send_request(
            client,
            Method::POST,
            endpoint.as_str(),
            Some(&frappe_auth),
            Some(&Value::Object(payload.clone())),
        )
        .await
        {
            Ok(_) => {}
            Err(create_error) => {
                let unique_conflict = create_error.contains("UniqueValidationError");
                let create_error = frappe_configuration_error(settings, create_error);
                let lookup_attempts = if unique_conflict {
                    MAX_CREATE_CONFLICT_LOOKUPS
                } else {
                    1
                };
                let mut winner = None;
                for attempt in 0..lookup_attempts {
                    winner = find_frappe_record(settings, client, &frappe_auth, &customer_id)
                        .await
                        .map_err(|lookup_error| {
                            format!(
                                "Frappe CRM create failed: {create_error}; follow-up lookup also failed: {lookup_error}"
                            )
                        })?;
                    if winner.is_some() || attempt + 1 == lookup_attempts {
                        break;
                    }
                    tokio::time::sleep(Duration::from_millis(100 * (attempt as u64 + 1))).await;
                }
                if let Some((name, received)) = winner {
                    let endpoint = url_with_path_segments(
                        &settings.frappe_url,
                        &["api", "resource", &settings.doctype, &name],
                    )
                    .map_err(|_| "invalid Frappe CRM URL".to_owned())?;
                    payload.remove(&settings.date_received_field);
                    insert_date_received(settings, record, received.as_deref(), &mut payload);
                    send_request(
                        client,
                        Method::PUT,
                        endpoint.as_str(),
                        Some(&frappe_auth),
                        Some(&Value::Object(payload)),
                    )
                    .await?;
                } else {
                    return Err(create_error);
                }
            }
        }
    }
    Ok(customer_id)
}

fn queue_dir(settings: &Settings) -> PathBuf {
    settings.state_dir.join("queue")
}

async fn enqueue_record(state: &AppState, record: &Value) -> Result<(), String> {
    let _guard = state.queue_lock.lock().await;
    let directory = queue_dir(&state.settings);
    fs::create_dir_all(&directory).map_err(|error| error.to_string())?;
    fs::set_permissions(&directory, fs::Permissions::from_mode(0o700))
        .map_err(|error| error.to_string())?;

    let data = serde_json::to_vec(record)
        .map_err(|_| "could not encode webhook event".to_owned())?;
    let mut queued_events = 0usize;
    let mut queued_bytes = 0u64;
    for entry in fs::read_dir(&directory).map_err(|error| error.to_string())? {
        let entry = entry.map_err(|error| error.to_string())?;
        if entry.path().extension().is_some_and(|extension| {
            extension == "json" || extension == "failed"
        }) {
            queued_events += 1;
            queued_bytes = queued_bytes.saturating_add(
                entry.metadata().map_err(|error| error.to_string())?.len(),
            );
        }
    }
    if queued_events >= MAX_QUEUED_EVENTS
        || queued_bytes.saturating_add(data.len() as u64) > MAX_QUEUED_BYTES
    {
        return Err("webhook queue is full".to_owned());
    }

    let sequence = QUEUE_SEQUENCE.fetch_add(1, Ordering::Relaxed);
    let id = format!(
        "{:020}-{}-{sequence}",
        SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap_or_default()
            .as_nanos(),
        std::process::id()
    );
    let temporary = directory.join(format!(".{id}.tmp"));
    let destination = directory.join(format!("event-{id}.json"));
    let result = (|| -> std::io::Result<()> {
        let mut file = OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(&temporary)?;
        file.write_all(&data)?;
        file.sync_all()?;
        fs::rename(&temporary, &destination)?;
        fs::File::open(&directory)?.sync_all()
    })();
    if let Err(error) = result {
        let _ = fs::remove_file(&temporary);
        return Err(format!("could not persist webhook event: {error}"));
    }

    state.queue_notify.notify_one();
    Ok(())
}

struct QueuedEvent {
    path: PathBuf,
    id: String,
    attempt: u32,
    due: u64,
}

fn parse_queued_event(path: PathBuf) -> Option<QueuedEvent> {
    let filename = path.file_name()?.to_str()?.strip_suffix(".json")?;
    if let Some(id) = filename.strip_prefix("event-") {
        let id = id.to_owned();
        return Some(QueuedEvent {
            path,
            id,
            attempt: 0,
            due: 0,
        });
    }

    let retry = filename.strip_prefix("retry-")?;
    let mut parts = retry.splitn(3, '-');
    let due = parts.next()?.parse::<u64>().ok()?;
    let attempt = parts.next()?.parse::<u32>().ok()?;
    let id = parts.next()?.to_owned();
    Some(QueuedEvent {
        path,
        id,
        attempt,
        due,
    })
}

fn queue_retry_due(attempt: u32) -> u64 {
    let exponent = attempt.saturating_sub(1).min(7);
    let base = 30u64.saturating_mul(2u64.saturating_pow(exponent)).min(3_600);
    let jitter_range = base / 2;
    let jitter = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_nanos() as u64
        % (jitter_range + 1);
    now_seconds().saturating_add((base / 2 + jitter).min(3_600))
}

fn retryable_queue_error(error: &str) -> bool {
    if error.starts_with("Pancake API returned success=false") {
        return true;
    }

    let status = error
        .split_once(" failed with HTTP ")
        .and_then(|(_, value)| value.get(..3))
        .and_then(|value| value.parse::<u16>().ok());
    match status {
        Some(408 | 429) => true,
        Some(status) => status >= 500,
        None => {
            error.contains(" transport failed after ")
                || error.contains(" could not read the successful HTTP ")
                || error.contains("error response body could not be read")
                || error.contains("remote response was invalid JSON")
                || error == "remote HTTP request failed"
                || error == "remote HTTP request failed after retries"
                || error == "could not read the remote HTTP response"
        }
    }
}

fn reschedule_queued_event(event: &QueuedEvent, directory: &Path) -> Result<(), String> {
    let attempt = event.attempt.saturating_add(1);
    let due = queue_retry_due(attempt);
    let destination = directory.join(format!("retry-{due:020}-{attempt:04}-{}.json", event.id));
    fs::rename(&event.path, destination).map_err(|error| error.to_string())?;
    fs::File::open(directory)
        .and_then(|directory| directory.sync_all())
        .map_err(|error| error.to_string())
}

async fn process_queue(
    settings: &Settings,
    credentials: &Credentials,
    client: &Client,
    notifier: &MatrixNotifier,
) -> Result<(), String> {
    let directory = queue_dir(settings);
    let mut events = fs::read_dir(&directory)
        .map_err(|error| error.to_string())?
        .filter_map(Result::ok)
        .map(|entry| entry.path())
        .filter(|path| path.extension().is_some_and(|extension| extension == "json"))
        .filter_map(parse_queued_event)
        .collect::<Vec<_>>();
    events.sort_by(|left, right| left.id.cmp(&right.id));

    let now = now_seconds();
    let mut blocked_customers = HashSet::new();
    for event in events {
        let data = match fs::read(&event.path) {
            Ok(data) => data,
            Err(error) => {
                eprintln!("Could not read queued webhook event: {error}");
                continue;
            }
        };
        let record: Value = match serde_json::from_slice(&data) {
            Ok(record) => record,
            Err(error) => {
                eprintln!("Discarding invalid queued webhook event: {error}");
                let invalid = event.path.with_extension("invalid");
                let _ = fs::rename(&event.path, invalid);
                continue;
            }
        };
        let Some(customer_id) = pancake_customer_id(&record) else {
            let conversation = conversation_id(&record)
                .map(|id| format!(" for conversation {id}"))
                .unwrap_or_default();
            eprintln!(
                "Queued Pancake webhook{conversation} has no customer ID; scheduled repair will synchronize it."
            );
            fs::remove_file(&event.path).map_err(|error| error.to_string())?;
            continue;
        };
        if blocked_customers.contains(&customer_id) {
            continue;
        }
        if event.due > now {
            blocked_customers.insert(customer_id);
            continue;
        }

        let result = sync_record(settings, credentials, client, &record)
            .await
            .map_err(|error| {
                format!(
                    "Pancake record ({}) could not be synchronized: {error}",
                    record_context(&record)
                )
            });
        match result {
            Ok(_) => {
                fs::remove_file(&event.path).map_err(|error| error.to_string())?;
                fs::File::open(&directory)
                    .and_then(|directory| directory.sync_all())
                    .map_err(|error| error.to_string())?;
            }
            Err(error) => {
                let next_attempt = event.attempt.saturating_add(1);
                if !retryable_queue_error(&error) || next_attempt >= MAX_QUEUE_ATTEMPTS {
                    let failed = event.path.with_extension("failed");
                    fs::rename(&event.path, failed).map_err(|error| error.to_string())?;
                    fs::File::open(&directory)
                        .and_then(|directory| directory.sync_all())
                        .map_err(|error| error.to_string())?;
                    notifier
                        .report(
                            &format!(
                                "webhook processing ({}, attempt {next_attempt}/{MAX_QUEUE_ATTEMPTS}; permanently failed and moved to .failed)",
                                record_context(&record)
                            ),
                            &error,
                        )
                        .await;
                    continue;
                }

                reschedule_queued_event(&event, &directory)?;
                blocked_customers.insert(customer_id);
                if event.attempt == 0 || event.attempt % 6 == 5 {
                    notifier
                        .report(
                            &format!(
                                "webhook processing ({}, retry {next_attempt}/{MAX_QUEUE_ATTEMPTS}; another retry scheduled)",
                                record_context(&record)
                            ),
                            &error,
                        )
                        .await;
                } else {
                    eprintln!("Queued Pancake webhook retry failed: {error}");
                }
            }
        }
    }
    Ok(())
}

async fn run_queue_worker(
    state: Arc<AppState>,
    credentials: Credentials,
    client: Client,
    notifier: MatrixNotifier,
) {
    let mut interval = tokio::time::interval(Duration::from_secs(5));
    loop {
        tokio::select! {
            _ = state.queue_notify.notified() => {}
            _ = interval.tick() => {}
        }
        if let Err(error) = process_queue(
            &state.settings,
            &credentials,
            &client,
            &notifier,
        )
        .await
        {
            eprintln!("Could not process Pancake webhook queue: {error}");
        }
    }
}

fn check_pancake_success(response: &Value) -> Result<(), String> {
    if response.get("success") != Some(&Value::Bool(false)) {
        return Ok(());
    }

    let details = [
        "message",
        "error",
        "error_code",
        "message_code",
        "permission",
    ]
    .into_iter()
    .filter_map(|field| {
        response
            .get(field)
            .and_then(value_string)
            .map(|value| format!("{field}: {value}"))
    })
    .collect::<Vec<_>>();

    if details.is_empty() {
        Err("Pancake API returned success=false without diagnostic fields".to_owned())
    } else {
        Err(format!(
            "Pancake API returned success=false ({})",
            details.join(", ")
        ))
    }
}

fn save_cursor(state: &Path, timestamp: u64) -> Result<(), String> {
    let temp = state.join("cursor.tmp");
    fs::write(&temp, timestamp.to_string()).map_err(|error| error.to_string())?;
    fs::rename(temp, state.join("cursor")).map_err(|error| error.to_string())
}

pub async fn repair(
    settings: &Settings,
    credentials: &Credentials,
    client: &Client,
) -> Result<(), String> {
    fs::create_dir_all(&settings.state_dir).map_err(|error| error.to_string())?;
    let cursor = fs::read_to_string(settings.state_dir.join("cursor")).unwrap_or_default();
    let since = cursor
        .trim()
        .parse::<u64>()
        .unwrap_or(0)
        .saturating_sub(60);
    let started_at = now_seconds();
    let mut last_conversation_id = String::new();
    let mut page = 1usize;

    loop {
        let after = if last_conversation_id.is_empty() {
            "start"
        } else {
            last_conversation_id.as_str()
        };
        let context = format!(
            "Pancake conversation-list page {page} (since={since}, until={started_at}, after conversation={after})"
        );
        let url = pancake_url(
            settings,
            credentials,
            since,
            started_at,
            &last_conversation_id,
        )
        .map_err(|error| format!("{context}: {error}"))?;
        let response = send_request(client, Method::GET, url.as_str(), None, None)
            .await
            .map_err(|error| format!("{context}: {error}"))?;
        let response = parse_json_response(&response, url.as_str(), None)
            .map_err(|error| format!("{context}: {error}"))?;
        check_pancake_success(&response)
            .map_err(|error| format!("{context}: {error}"))?;
        let records = response
            .get("conversations")
            .and_then(Value::as_array)
            .cloned()
            .ok_or_else(|| {
                format!("{context}: response did not contain a conversations array")
            })?;
        if records.is_empty() {
            break;
        }
        for (index, record) in records.iter().enumerate() {
            sync_record(settings, credentials, client, record)
                .await
                .map_err(|error| {
                    format!(
                        "{context}, record {}/{} ({}): {error}",
                        index + 1,
                        records.len(),
                        record_context(record)
                    )
                })?;
        }
        if records.len() < 60 {
            break;
        }

        let next = records
            .last()
            .and_then(conversation_id)
            .filter(|value| !value.is_empty())
            .ok_or_else(|| {
                format!("{context}: final conversation record has no conversation id")
            })?;
        if next == last_conversation_id {
            return Err(format!(
                "{context}: pagination cursor did not advance beyond {next}"
            ));
        }
        last_conversation_id = next;
        page = page.saturating_add(1);
        tokio::time::sleep(Duration::from_millis(250)).await;
    }

    save_cursor(&settings.state_dir, started_at)
        .map_err(|error| format!("saving scheduled repair cursor {started_at}: {error}"))
}

fn ip_allowed(ip: IpAddr, configured: &str) -> bool {
    let Some((network, prefix)) = configured.split_once('/') else {
        return configured.parse::<IpAddr>().ok() == Some(ip);
    };
    let Ok(network) = network.parse::<IpAddr>() else {
        return false;
    };
    let Ok(prefix) = prefix.parse::<u8>() else {
        return false;
    };
    match (ip, network) {
        (IpAddr::V4(ip), IpAddr::V4(network)) if prefix <= 32 => {
            let mask = u32::MAX.checked_shl(32 - u32::from(prefix)).unwrap_or(0);
            u32::from(ip) & mask == u32::from(network) & mask
        }
        (IpAddr::V6(ip), IpAddr::V6(network)) if prefix <= 128 => {
            let mask = u128::MAX.checked_shl(128 - u32::from(prefix)).unwrap_or(0);
            u128::from(ip) & mask == u128::from(network) & mask
        }
        _ => false,
    }
}

fn json_response(status: StatusCode, body: Value) -> Response {
    (status, axum::Json(body)).into_response()
}

async fn readiness() -> Response {
    json_response(StatusCode::OK, json!({"ready": true}))
}

fn normalize_webhook(payload: &Value) -> Option<Value> {
    let conversation = json_path(payload, &["data", "conversation"])
        .or_else(|| json_path(payload, &["conversation"]))
        .or_else(|| json_path(payload, &["data"]))
        .unwrap_or(payload);
    let mut record = conversation.as_object()?.clone();
    if let Some(message) = json_path(payload, &["data", "message"])
        .or_else(|| json_path(payload, &["message"]))
        .or_else(|| conversation.get("message"))
    {
        record.insert("message".to_owned(), message.clone());
    }
    if !record.contains_key("customer_id") {
        if let Some(customer_id) = json_path(payload, &["data", "customer_id"])
            .or_else(|| payload.get("customer_id"))
        {
            record.insert("customer_id".to_owned(), customer_id.clone());
        }
    }
    Some(Value::Object(record))
}

async fn webhook(
    State(state): State<Arc<AppState>>,
    headers: HeaderMap,
    body: Bytes,
) -> Response {
    let source = headers
        .get("cf-connecting-ip")
        .and_then(|value| value.to_str().ok())
        .map(str::trim)
        .and_then(|value| value.parse::<IpAddr>().ok());
    if !source
        .map(|ip| {
            state
                .settings
                .webhook_allowed_ips
                .iter()
                .any(|allowed| ip_allowed(ip, allowed))
        })
        .unwrap_or(false)
    {
        return json_response(StatusCode::FORBIDDEN, json!({}));
    }

    let payload: Value = match serde_json::from_slice(&body) {
        Ok(payload) => payload,
        Err(_) => return json_response(StatusCode::BAD_REQUEST, json!({})),
    };
    let Some(record) = normalize_webhook(&payload) else {
        return json_response(StatusCode::BAD_REQUEST, json!({}));
    };
    match enqueue_record(&state, &record).await {
        Ok(()) => json_response(StatusCode::OK, json!({"accepted": true})),
        Err(error) => {
            eprintln!("Could not accept Pancake webhook: {error}");
            json_response(StatusCode::SERVICE_UNAVAILABLE, json!({}))
        }
    }
}

pub async fn serve(
    settings: &Settings,
    credentials: &Credentials,
    http_client: &Client,
    notifier: &MatrixNotifier,
) -> Result<(), String> {
    fs::create_dir_all(&settings.state_dir).map_err(|error| error.to_string())?;
    if let Some(parent) = settings.socket_path.parent() {
        fs::create_dir_all(parent).map_err(|error| error.to_string())?;
    }
    if settings.socket_path.exists() {
        fs::remove_file(&settings.socket_path)
            .map_err(|_| format!("could not remove stale socket {}", settings.socket_path.display()))?;
    }
    let listener = UnixListener::bind(&settings.socket_path)
        .map_err(|_| format!("could not bind webhook socket {}", settings.socket_path.display()))?;
    fs::set_permissions(
        &settings.socket_path,
        fs::Permissions::from_mode(0o660),
    )
    .map_err(|_| format!("could not set webhook socket permissions {}", settings.socket_path.display()))?;

    let queue_directory = queue_dir(settings);
    fs::create_dir_all(&queue_directory).map_err(|error| error.to_string())?;
    fs::set_permissions(&queue_directory, fs::Permissions::from_mode(0o700))
        .map_err(|error| error.to_string())?;

    let state = Arc::new(AppState {
        settings: settings.clone(),
        queue_lock: Arc::new(Mutex::new(())),
        queue_notify: Arc::new(Notify::new()),
    });
    tokio::spawn(run_queue_worker(
        state.clone(),
        credentials.clone(),
        http_client.clone(),
        notifier.clone(),
    ));
    let app = Router::new()
        .route("/healthz/readiness", get(readiness))
        .route("/webhook", post(webhook))
        .layer(DefaultBodyLimit::max(MAX_BODY))
        .with_state(state);
    axum::serve(listener, app)
        .await
        .map_err(|_| "Pancake webhook server stopped unexpectedly".to_owned())
}

pub fn load_settings(args: &[String]) -> Result<Settings, String> {
    Ok(Settings {
        pancake_page_id: PathBuf::from(setting(args, "--pancake-page-id")?),
        pancake_page_access_token: PathBuf::from(setting(args, "--pancake-page-access-token")?),
        frappe_api_key: PathBuf::from(setting(args, "--frappe-api-key")?),
        frappe_api_secret: PathBuf::from(setting(args, "--frappe-api-secret")?),
        pancake_url: setting(args, "--pancake-url")?,
        frappe_url: setting(args, "--frappe-url")?,
        doctype: setting(args, "--doctype")?,
        external_id_field: setting(args, "--external-id-field")?,
        date_received_field: setting(args, "--date-received-field")?,
        lead_source: setting(args, "--lead-source")?,
        duplicate_older_than: duplicate_duration(args)?,
        socket_path: PathBuf::from(setting(args, "--socket-path")?),
        state_dir: PathBuf::from(setting(args, "--state-dir")?),
        webhook_allowed_ips: setting(args, "--webhook-allowed-ips")?
            .split(',')
            .map(str::to_owned)
            .collect(),
        matrix_socket_path: PathBuf::from(setting(args, "--matrix-socket")?),
        matrix_totp_secret: PathBuf::from(setting(args, "--matrix-totp-secret")?),
        instance: setting(args, "--instance")?,
    })
}

#[cfg(test)]
mod tests {
    use super::{
        base32_decode, check_pancake_success, compact_response_error, conversation_id,
        duplicate_cutoff, duplicate_duration, first_string, frappe_configuration_error,
        frappe_date, ip_allowed, json_path, load_settings, normalize_webhook,
        pancake_customer_id, pancake_date_received, parse_duration, request_context,
        request_retry_delay, retryable_method, retryable_queue_error, retryable_status,
        setting, should_duplicate, system_date, totp, url_with_path_segments,
        MAX_ERROR_BODY_BYTES, MAX_ERROR_DETAIL_CHARS,
    };
    use axum::http::{Method, StatusCode};
    use serde_json::json;
    use std::net::IpAddr;
    use std::time::Duration;

    fn configuration_test_settings() -> super::Settings {
        let args = [
            "--pancake-page-id",
            "/dev/null",
            "--pancake-page-access-token",
            "/dev/null",
            "--frappe-api-key",
            "/dev/null",
            "--frappe-api-secret",
            "/dev/null",
            "--pancake-url",
            "https://pancake.example.org/api/public_api/v2",
            "--frappe-url",
            "https://frappe.example.org",
            "--doctype",
            "CRM Lead",
            "--external-id-field",
            "custom_pancake_customer_id",
            "--date-received-field",
            "custom_pancake_date_received",
            "--lead-source",
            "Pancake",
            "--duplicate-older-than",
            "30d",
            "--socket-path",
            "/run/pancake/webhook.sock",
            "--state-dir",
            "/var/lib/pancake",
            "--webhook-allowed-ips",
            "203.171.22.6",
            "--matrix-socket",
            "/run/matrix.sock",
            "--matrix-totp-secret",
            "/dev/null",
            "--instance",
            "test",
        ]
        .into_iter()
        .map(str::to_owned)
        .collect::<Vec<_>>();
        load_settings(&args).unwrap()
    }

    #[test]
    fn missing_lead_source_error_explains_required_frappe_setup() {
        let settings = configuration_test_settings();
        let error = frappe_configuration_error(
            &settings,
            r#"POST https://frappe.example.org/api/resource/CRM%20Lead failed with HTTP 417; response body: {"exc_type":"LinkValidationError","_server_messages":"Could not find Source: Pancake"}"#.to_owned(),
        );
        assert!(error.contains("CRM Lead Source \"Pancake\" does not exist"));
        assert!(error.contains("create that record in the CRM Lead Source DocType"));
        assert!(error.contains("lead-source"));
    }

    #[test]
    fn rejected_custom_field_error_identifies_the_option_to_check() {
        let settings = configuration_test_settings();
        let error = frappe_configuration_error(
            &settings,
            "GET https://frappe.example.org/api/resource/CRM%20Lead failed with HTTP 417; response body: Field not permitted in query: custom_pancake_customer_id".to_owned(),
        );
        assert!(error.contains("configured CRM Lead field \"custom_pancake_customer_id\""));
        assert!(error.contains("external-id-field"));
        assert!(error.contains("verify the field and its permissions"));
    }

    #[test]
    fn duplicate_customer_id_error_explains_cutoff_and_uniqueness_conflict() {
        let settings = configuration_test_settings();
        let original = r#"POST failed with HTTP 417; response body: {"exc_type":"UniqueValidationError","message":"custom_pancake_customer_id already exists"}"#;
        let error = frappe_configuration_error(&settings, original.to_owned());
        assert!(error.starts_with(original));
        assert!(error.contains("duplicate-older-than"));
        assert!(error.contains("non-unique external-ID field"));
        assert!(error.contains("read permissions"));
        let unrelated = original.replace("custom_pancake_customer_id", "email");
        assert_eq!(frappe_configuration_error(&settings, unrelated.clone()), unrelated);
        let mut settings = settings;
        settings.duplicate_older_than = None;
        assert_eq!(frappe_configuration_error(&settings, original.to_owned()), original);
    }

    #[test]
    fn phone_number_uses_contact_fields_and_skips_empty_recent_numbers() {
        for record in [
            json!({"page_customer": {"phone_number": "555-0100"}}),
            json!({"customer": {"phone_number": "555-0100"}}),
            json!({"customer": {"phone": "555-0100"}}),
            json!({"phone": "555-0100"}),
            json!({"page_customer": {"phone_number": " "}, "recent_phone_numbers": [
                {}, {"phone_number": null}, {"phone_number": " "}, {"phone_number": "555-0100"}
            ]}),
        ] {
            assert_eq!(super::pancake_phone_number(&record).as_deref(), Some("555-0100"));
        }
    }

    #[tokio::test]
    async fn sync_skips_contacts_without_phone_numbers_before_frappe_lookup() {
        let mut settings = configuration_test_settings();
        settings.frappe_url = "http://127.0.0.1:1".to_owned();
        let credentials = super::Credentials {
            pancake_page_id: String::new(),
            pancake_page_access_token: String::new(),
            frappe_api_key: String::new(),
            frappe_api_secret: String::new(),
        };
        let client = reqwest::Client::builder()
            .no_proxy()
            .timeout(Duration::from_millis(100))
            .build()
            .unwrap();
        for record in [
            json!({"customer_id": "customer-1"}),
            json!({"customer_id": "customer-1", "phone": null}),
            json!({"customer_id": "customer-1", "page_customer": {"phone_number": " "}}),
            json!({"customer_id": "customer-1", "recent_phone_numbers": [{"phone_number": ""}]}),
        ] {
            assert_eq!(
                super::sync_record(&settings, &credentials, &client, &record).await.unwrap(),
                "customer-1"
            );
        }
    }

    #[test]
    fn base32_decode_accepts_rfc4648_secret_with_padding_and_whitespace() {
        assert_eq!(
            base32_decode("jbsw y3dp ehpk3pxp==").as_deref(),
            Some(&b"Hello!\xde\xad\xbe\xef"[..])
        );
    }

    #[test]
    fn flags_have_no_defaults() {
        assert!(setting(&[], "--socket-path").is_err());
        assert!(setting(&["--socket-path".into()], "--socket-path").is_err());
        assert!(setting(
            &["--socket-path".into(), "--state-dir".into()],
            "--socket-path"
        )
        .is_err());
        assert!(load_settings(&[]).is_err());
    }

    #[test]
    fn api_failure_is_not_treated_as_success() {
        assert!(check_pancake_success(&json!({"success": false})).is_err());
        assert!(check_pancake_success(&json!({"success": true})).is_ok());
    }

    #[test]
    fn request_context_excludes_query_parameters_and_url_credentials() {
        assert_eq!(
            request_context(
                &Method::GET,
                "https://user:password@frappe.example.org/api/resource/CRM%20Lead?filters=private&page_access_token=secret"
            ),
            "GET https://frappe.example.org/api/resource/CRM%20Lead"
        );
    }

    #[test]
    fn response_error_details_redact_credentials_and_truncate_long_bodies() {
        let detail = compact_response_error(
            br#"{"exception":"invalid request page-token frappe-key:frappe-secret"}"#,
            "https://pancake.example.org/conversations?page_access_token=page-token",
            Some("token frappe-key:frappe-secret"),
        )
        .unwrap();
        assert!(!detail.contains("page-token"));
        assert!(!detail.contains("frappe-key"));
        assert!(!detail.contains("frappe-secret"));
        assert!(detail.contains("[redacted]"));

        let long_body = vec![b'x'; MAX_ERROR_DETAIL_CHARS + 100];
        let detail = compact_response_error(&long_body, "https://example.org", None).unwrap();
        assert!(detail.ends_with("…[truncated]"));
        assert!(detail.chars().count() < MAX_ERROR_DETAIL_CHARS + 20);
    }

    #[test]
    fn invalid_json_response_includes_a_redacted_body_excerpt() {
        let error = super::parse_json_response(
            br#"{"message":"upstream rejected the request","page_access_token":"page-token","authorization":"frappe-key:frappe-secret",invalid"#,
            "https://pancake.example.org/conversations?page_access_token=page-token",
            Some("token frappe-key:frappe-secret"),
        )
        .unwrap_err();
        assert!(error.contains("remote response was invalid JSON"));
        assert!(error.contains("upstream rejected the request"));
        assert!(!error.contains("page-token"));
        assert!(!error.contains("frappe-key"));
        assert!(!error.contains("frappe-secret"));
    }

    #[tokio::test]
    async fn error_response_body_is_bounded_before_compaction() {
        use std::io::{Read, Write};
        use std::net::TcpListener;
        use std::thread;

        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let address = listener.local_addr().unwrap();
        let body = vec![b'x'; MAX_ERROR_BODY_BYTES + 128];
        let body_length = body.len();
        let worker = thread::spawn(move || {
            let (mut stream, _) = listener.accept().unwrap();
            let mut request = [0_u8; 1_024];
            let _ = stream.read(&mut request).unwrap();
            write!(
                stream,
                "HTTP/1.1 500 Internal Server Error\r\nContent-Length: {body_length}\r\nConnection: close\r\n\r\n"
            )
            .unwrap();
            let _ = stream.write_all(&body);
        });

        let client = reqwest::Client::builder().no_proxy().build().unwrap();
        let mut response = client
            .get(format!("http://{address}/"))
            .send()
            .await
            .unwrap();
        assert_eq!(response.status(), StatusCode::INTERNAL_SERVER_ERROR);
        let (body, truncated) = super::read_error_body(&mut response).await.unwrap();
        assert_eq!(body.len(), MAX_ERROR_BODY_BYTES);
        assert!(truncated);
        worker.join().unwrap();
    }

    #[test]
    fn request_retries_only_idempotent_methods() {
        assert!(retryable_method(&Method::GET));
        assert!(retryable_method(&Method::PUT));
        assert!(!retryable_method(&Method::POST));
        assert!(!retryable_method(&Method::DELETE));
    }

    #[test]
    fn request_retries_transient_statuses_only() {
        assert!(retryable_status(StatusCode::REQUEST_TIMEOUT));
        assert!(retryable_status(StatusCode::TOO_MANY_REQUESTS));
        assert!(retryable_status(StatusCode::BAD_GATEWAY));
        assert!(!retryable_status(StatusCode::BAD_REQUEST));
        assert!(!retryable_status(StatusCode::UNAUTHORIZED));
    }

    #[test]
    fn request_retry_delay_honors_numeric_retry_after() {
        assert_eq!(request_retry_delay(Some("12"), 0), Duration::from_secs(12));
        assert_eq!(request_retry_delay(Some("900"), 0), Duration::from_secs(300));
    }

    #[test]
    fn queued_events_retry_only_transient_failures() {
        assert!(retryable_queue_error("remote HTTP request failed"));
        assert!(retryable_queue_error("remote HTTP request failed with HTTP 429"));
        assert!(retryable_queue_error("remote HTTP request failed with HTTP 503"));
        assert!(retryable_queue_error(
            "GET https://frappe.example.org/api/resource/CRM%20Lead transport failed after 4 attempt(s): connection refused"
        ));
        assert!(retryable_queue_error(
            "GET https://frappe.example.org/api/resource/CRM%20Lead failed with HTTP 503 after 4 attempt(s); response body: unavailable"
        ));
        assert!(retryable_queue_error("Pancake API returned success=false"));
        assert!(retryable_queue_error(
            "Pancake API returned success=false (message: rate limited, error_code: 106)"
        ));
        assert!(retryable_queue_error(
            "Pancake API returned success=false (message: remote HTTP 400 rejected)"
        ));
        assert!(!retryable_queue_error("remote HTTP request failed with HTTP 400"));
        assert!(!retryable_queue_error("remote HTTP request failed with HTTP 401"));
        assert!(!retryable_queue_error(
            "Pancake record (conversation_id=conversation-1): GET https://frappe.example.org/api/resource/CRM%20Lead failed with HTTP 417 after 1 attempt(s); response body: expectation failed"
        ));
    }

    #[test]
    fn url_path_segments_encode_dynamic_path_values() {
        let url = url_with_path_segments(
            "https://frappe.example.org/base/",
            &["api", "resource", "CRM Lead/100%", "CRM-LEAD/1"],
        )
        .unwrap();
        assert_eq!(
            url.path(),
            "/base/api/resource/CRM%20Lead%2F100%25/CRM-LEAD%2F1"
        );
    }

    #[test]
    fn ip_allowlist_matches_addresses_and_networks() {
        assert!(ip_allowed(
            "203.171.22.6".parse::<IpAddr>().unwrap(),
            "203.171.22.0/24"
        ));
        assert!(!ip_allowed(
            "203.171.23.6".parse::<IpAddr>().unwrap(),
            "203.171.22.0/24"
        ));
        assert!(ip_allowed(
            "2001:db8::1".parse::<IpAddr>().unwrap(),
            "2001:db8::/32"
        ));
    }

    #[test]
    fn customer_identity_is_distinct_from_conversation_identity() {
        let record = json!({
            "id": "conversation-1",
            "customer_id": "customer-1"
        });
        assert_eq!(conversation_id(&record).as_deref(), Some("conversation-1"));
        assert_eq!(pancake_customer_id(&record).as_deref(), Some("customer-1"));
        assert_eq!(pancake_customer_id(&json!({"id": "conversation-1"})), None);
    }

    #[test]
    fn webhook_data_is_normalized() {
        let payload = json!({
            "data": {
                "conversation": {"id": "conversation-1"},
                "message": {"text": "hello"}
            }
        });
        let normalized = normalize_webhook(&payload).unwrap();
        assert_eq!(conversation_id(&normalized).as_deref(), Some("conversation-1"));
        assert_eq!(json_path(&normalized, &["message", "text"]), Some(&json!("hello")));
        let payload = json!({
            "data": {
                "customer_id": "customer-1",
                "conversation": {"id": "conversation-1"}
            }
        });
        let normalized = normalize_webhook(&payload).unwrap();
        assert_eq!(pancake_customer_id(&normalized).as_deref(), Some("customer-1"));
    }

    #[test]
    fn field_mapping_uses_candidate_paths() {
        let record = json!({"page_customer": {"name": "Ada"}, "email": "ada@example.com"});
        assert_eq!(
            first_string(&record, &[&["page_customer", "name"], &["customer_name"]]).as_deref(),
            Some("Ada")
        );
        assert_eq!(first_string(&record, &[&["email"]]).as_deref(), Some("ada@example.com"));
    }

    #[test]
    fn frappe_date_normalizes_pancake_timestamps() {
        assert_eq!(
            frappe_date("2024-12-25T11:06:07.000000").as_deref(),
            Some("2024-12-25")
        );
        assert_eq!(frappe_date("2024-12-25 11:06:07").as_deref(), Some("2024-12-25"));
        assert_eq!(frappe_date("2024-12-25").as_deref(), Some("2024-12-25"));
        assert_eq!(frappe_date("not a date"), None);
        assert_eq!(frappe_date("2024-13-25T11:06:07"), None);
    }

    #[test]
    fn date_received_prefers_conversation_creation_time() {
        let repair = json!({"inserted_at": "2025-02-01T00:00:00.000000"});
        assert_eq!(pancake_date_received(&repair).as_deref(), Some("2025-02-01"));
        let webhook = json!({"message": {"inserted_at": "2024-12-25T11:06:07.000000"}});
        assert_eq!(pancake_date_received(&webhook).as_deref(), Some("2024-12-25"));
        let both = json!({
            "inserted_at": "2025-02-01T00:00:00",
            "message": {"inserted_at": "2024-12-25T11:06:07"}
        });
        assert_eq!(pancake_date_received(&both).as_deref(), Some("2025-02-01"));
        assert_eq!(pancake_date_received(&json!({"id": "conversation-1"})), None);
    }

    #[test]
    fn duplicate_duration_is_optional_and_must_be_a_systemd_style_duration() {
        assert_eq!(duplicate_duration(&[]).unwrap(), None);
        assert!(duplicate_duration(&["--duplicate-older-than".into()]).is_err());
        assert!(duplicate_duration(&["--duplicate-older-than".into(), "--state-dir".into()]).is_err());
        assert!(duplicate_duration(&["--duplicate-older-than".into(), "".into()]).is_err());
        assert!(duplicate_duration(&["--duplicate-older-than".into(), "null".into()]).is_err());
        assert_eq!(
            duplicate_duration(&["--duplicate-older-than".into(), "30d".into()]).unwrap(),
            Some(Duration::from_secs(2_592_000))
        );
        assert_eq!(
            duplicate_duration(&["--duplicate-older-than".into(), "90min".into()]).unwrap(),
            Some(Duration::from_secs(5_400))
        );
        assert_eq!(parse_duration("1w"), Some(604_800));
        assert!(
            duplicate_duration(&["--duplicate-older-than".into(), "2025-06-01".into()]).is_err()
        );
        assert!(duplicate_duration(&["--duplicate-older-than".into(), "30".into()]).is_err());
    }

    #[test]
    fn duration_cutoff_is_computed_by_coreutils_date() {
        assert_eq!(system_date("@0").unwrap(), "1970-01-01");
        assert_eq!(system_date("2025-06-01").unwrap(), "2025-06-01");
        assert!(duplicate_cutoff(Duration::from_secs(2_592_000)).is_ok());
        assert!(duplicate_cutoff(Duration::from_secs(u64::MAX)).is_err());
    }

    #[test]
    fn duplication_requires_a_received_date_older_than_the_cutoff() {
        assert!(should_duplicate("2025-06-01", Some("2025-05-31")));
        assert!(!should_duplicate("2025-06-01", Some("2025-06-01")));
        assert!(!should_duplicate("2025-06-01", Some("2025-07-01")));
        assert!(!should_duplicate("2025-06-01", None));
    }

    #[test]
    fn pancake_api_errors_include_available_diagnostic_fields() {
        let error = check_pancake_success(&serde_json::json!({
            "success": false,
            "message": "You have reached the limit of requests",
            "error": "rate_limit_exceeded",
            "error_code": 106,
            "message_code": 42,
            "permission": "pages:read"
        }))
        .unwrap_err();

        assert_eq!(
            error,
            concat!(
                "Pancake API returned success=false (",
                "message: You have reached the limit of requests, ",
                "error: rate_limit_exceeded, ",
                "error_code: 106, ",
                "message_code: 42, ",
                "permission: pages:read)"
            )
        );
        assert_eq!(
            check_pancake_success(&serde_json::json!({"success": false})).unwrap_err(),
            "Pancake API returned success=false without diagnostic fields"
        );
    }

    #[test]
    fn totp_generates_the_expected_six_digit_code() {
        assert_eq!(totp(b"Hello!\xde\xad\xbe\xef", 1700000000, 30, 6), "324550");
    }
}
