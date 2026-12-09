use std::env;
use std::fs::{self, OpenOptions};
use std::io::{Read, Write};
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::os::unix::net::{UnixListener, UnixStream};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::mpsc::SyncSender;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

const MAX_BODY: usize = 1_048_576;

#[derive(Clone)]
struct Settings {
    credentials: PathBuf,
    pancake_url: String,
    frappe_url: String,
    doctype: String,
    external_id_field: String,
    socket_path: PathBuf,
    state_dir: PathBuf,
    webhook_allowed_ips: Vec<String>,
}

#[derive(Clone)]
struct Credentials {
    pancake_page_id: String,
    pancake_page_access_token: String,
    frappe_api_key: String,
    frappe_api_secret: String,
}

fn setting(args: &[String], key: &str) -> Result<String, String> {
    args.windows(2)
        .find(|pair| pair[0] == key)
        .filter(|pair| !pair[1].is_empty() && !pair[1].starts_with("--"))
        .map(|pair| pair[1].clone())
        .ok_or_else(|| format!("missing required flag {key}"))
}

fn jq(input: &str, expression: &str, args: &[(&str, &str)]) -> Result<String, String> {
    let mut command = Command::new("jq");
    command.arg("-r").arg("-c");
    for (key, value) in args {
        command.args(["--arg", *key, *value]);
    }
    command
        .arg(expression)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());

    let mut child = command
        .spawn()
        .map_err(|error| format!("could not start jq: {error}"))?;
    child
        .stdin
        .take()
        .unwrap()
        .write_all(input.as_bytes())
        .map_err(|error| error.to_string())?;
    let output = child
        .wait_with_output()
        .map_err(|error| error.to_string())?;
    if !output.status.success() {
        return Err(String::from_utf8_lossy(&output.stderr)
            .trim()
            .to_owned());
    }
    Ok(String::from_utf8_lossy(&output.stdout)
        .trim_end()
        .to_owned())
}

fn read_credentials(path: &Path) -> Result<Credentials, String> {
    let data = fs::read_to_string(path)
        .map_err(|error| format!("could not read credentials: {error}"))?;
    let get = |key: &str| -> Result<String, String> {
        let value = jq(&data, ".[$key] // empty", &[("key", key)])?;
        if value.is_empty() {
            Err(format!("missing credential {key}"))
        } else {
            Ok(value)
        }
    };

    Ok(Credentials {
        pancake_page_id: get("pancake_page_id")?,
        pancake_page_access_token: get("pancake_page_access_token")?,
        frappe_api_key: get("frappe_api_key")?,
        frappe_api_secret: get("frappe_api_secret")?,
    })
}

fn curl_escape(value: &str) -> String {
    format!(
        "\"{}\"",
        value
            .replace('\\', "\\\\")
            .replace('"', "\\\"")
            .replace('\n', "\\n")
            .replace('\r', "\\r")
    )
}

fn request(
    url: &str,
    method: &str,
    auth: Option<&str>,
    body: Option<&str>,
) -> Result<String, String> {
    let stamp = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_nanos();
    let path = env::temp_dir().join(format!(
        "pancake-crm-{stamp}-{}.conf",
        std::process::id()
    ));
    let mut file = OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .open(&path)
        .map_err(|error| error.to_string())?;

    writeln!(file, "url = {}", curl_escape(url)).map_err(|error| error.to_string())?;
    writeln!(file, "request = {}", curl_escape(method))
        .map_err(|error| error.to_string())?;
    if let Some(auth) = auth {
        writeln!(file, "header = {}", curl_escape(&format!("Authorization: {auth}")))
            .map_err(|error| error.to_string())?;
    }
    writeln!(file, "header = {}", curl_escape("Accept: application/json"))
        .map_err(|error| error.to_string())?;
    if let Some(body) = body {
        writeln!(file, "header = {}", curl_escape("Content-Type: application/json"))
            .map_err(|error| error.to_string())?;
        writeln!(file, "data = {}", curl_escape(body)).map_err(|error| error.to_string())?;
    }
    drop(file);

    let output = Command::new("curl")
        .args([
            "--config",
            path.to_str().unwrap(),
            "--silent",
            "--show-error",
            "--fail-with-body",
            "--max-time",
            "60",
        ])
        .output()
        .map_err(|error| format!("could not start curl: {error}"));
    let _ = fs::remove_file(path);
    let output = output?;
    if !output.status.success() {
        return Err("remote request failed".to_owned());
    }
    Ok(String::from_utf8_lossy(&output.stdout).into_owned())
}

fn uri(value: &str) -> String {
    value
        .bytes()
        .map(|byte| {
            if byte.is_ascii_alphanumeric() || b"-_.~".contains(&byte) {
                (byte as char).to_string()
            } else {
                format!("%{byte:02X}")
            }
        })
        .collect()
}

fn save_cursor(state: &Path, timestamp: u64) -> Result<(), String> {
    let temp = state.join("cursor.tmp");
    fs::write(&temp, timestamp.to_string()).map_err(|error| error.to_string())?;
    fs::rename(temp, state.join("cursor")).map_err(|error| error.to_string())
}

fn now_seconds() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs()
}

fn sync_record(
    settings: &Settings,
    credentials: &Credentials,
    record: &str,
) -> Result<String, String> {
    let id = jq(
        record,
        concat!(
            ".id // .conversation_id // .conversation.id // ",
            ".data.conversation.id // .data.id // empty | tostring"
        ),
        &[],
    )?;
    if id.is_empty() || id == "null" {
        return Err("Pancake record has no conversation id".to_owned());
    }

    let filters = jq(
        record,
        "[[$field, \"=\", $id]]",
        &[("field", &settings.external_id_field), ("id", &id)],
    )?;
    let query = format!(
        "{}/api/resource/{}?filters={}&fields={}&limit_page_length=1",
        settings.frappe_url.trim_end_matches('/'),
        uri(&settings.doctype),
        uri(&filters),
        uri("[\"name\"]")
    );
    let frappe_auth = format!(
        "token {}:{}",
        credentials.frappe_api_key, credentials.frappe_api_secret
    );
    let found = request(&query, "GET", Some(&frappe_auth), None)?;
    let name = jq(&found, ".data[0].name // empty", &[])?;
    let payload = jq(
        record,
        concat!(
            "{($field): ($id|tostring), ",
            "first_name: (.page_customer.name // .customer.name // .customer_name // ",
            ".from.name // .message.from.name // \"Pancake contact\"), ",
            "email: (.page_customer.email // .customer.email // .email // \"\"), ",
            "mobile_no: (.page_customer.phone_number // .customer.phone_number // ",
            ".customer.phone // .phone // .recent_phone_numbers[0] // \"\"), ",
            "source: \"Pancake\"} | with_entries(select(.value != null and .value != \"\"))"
        ),
        &[("field", &settings.external_id_field), ("id", &id)],
    )?;
    let url = if name.is_empty() {
        format!(
            "{}/api/resource/{}",
            settings.frappe_url.trim_end_matches('/'),
            uri(&settings.doctype)
        )
    } else {
        format!(
            "{}/api/resource/{}/{}",
            settings.frappe_url.trim_end_matches('/'),
            uri(&settings.doctype),
            uri(&name)
        )
    };
    let method = if name.is_empty() { "POST" } else { "PUT" };
    request(&url, method, Some(&frappe_auth), Some(&payload))?;
    Ok(id)
}

fn pancake_url(settings: &Settings, credentials: &Credentials, path: &str) -> String {
    format!(
        "{}/pages/{}/conversations{}page_access_token={}",
        settings.pancake_url.trim_end_matches('/'),
        uri(&credentials.pancake_page_id),
        path,
        uri(&credentials.pancake_page_access_token)
    )
}

fn check_pancake_success(response: &str) -> Result<(), String> {
    let success = jq(response, "if .success == false then false else true end", &[])?;
    if success == "false" {
        Err("Pancake API returned success=false".to_owned())
    } else {
        Ok(())
    }
}

fn repair(settings: &Settings, credentials: &Credentials) -> Result<(), String> {
    fs::create_dir_all(&settings.state_dir).map_err(|error| error.to_string())?;
    let cursor = fs::read_to_string(settings.state_dir.join("cursor")).unwrap_or_default();
    let since = cursor
        .trim()
        .parse::<u64>()
        .unwrap_or(0)
        .saturating_sub(60);
    let started_at = now_seconds();
    let mut last_conversation_id = String::new();

    loop {
        let mut query = format!("?since={since}&order_by=updated_at");
        if !last_conversation_id.is_empty() {
            query.push_str(&format!(
                "&last_conversation_id={}",
                uri(&last_conversation_id)
            ));
        }
        query.push('&');

        let response = request(&pancake_url(settings, credentials, &query), "GET", None, None)?;
        check_pancake_success(&response)?;
        let records = jq(&response, ".conversations // []", &[])?;
        let count = jq(&records, "length", &[])?
            .parse::<usize>()
            .map_err(|error| error.to_string())?;
        if count == 0 {
            break;
        }
        for index in 0..count {
            let record = jq(&records, ".[($i|tonumber)]", &[("i", &index.to_string())])?;
            sync_record(settings, credentials, &record)?;
        }
        if count < 60 {
            break;
        }

        let next = jq(&records, ".[length - 1].id // empty", &[])?;
        if next.is_empty() || next == last_conversation_id {
            return Err("Pancake pagination did not advance".to_owned());
        }
        last_conversation_id = next;
        std::thread::sleep(Duration::from_millis(250));
    }

    save_cursor(&settings.state_dir, started_at)
}

fn ip_allowed(ip: std::net::IpAddr, configured: &str) -> bool {
    let Some((network, prefix)) = configured.split_once('/') else {
        return configured.parse::<std::net::IpAddr>().ok() == Some(ip);
    };
    let Ok(network) = network.parse::<std::net::IpAddr>() else {
        return false;
    };
    let Ok(prefix) = prefix.parse::<u8>() else {
        return false;
    };
    match (ip, network) {
        (std::net::IpAddr::V4(ip), std::net::IpAddr::V4(network)) if prefix <= 32 => {
            let mask = u32::MAX.checked_shl(32 - u32::from(prefix)).unwrap_or(0);
            u32::from(ip) & mask == u32::from(network) & mask
        }
        (std::net::IpAddr::V6(ip), std::net::IpAddr::V6(network)) if prefix <= 128 => {
            let mask = u128::MAX.checked_shl(128 - u32::from(prefix)).unwrap_or(0);
            u128::from(ip) & mask == u128::from(network) & mask
        }
        _ => false,
    }
}

fn header<'a>(headers: &'a str, key: &str) -> Option<&'a str> {
    headers.lines().find_map(|line| {
        let (name, value) = line.split_once(':')?;
        if name.eq_ignore_ascii_case(key) {
            Some(value.trim())
        } else {
            None
        }
    })
}

fn respond(stream: &mut UnixStream, status: &str, body: &str) -> std::io::Result<()> {
    write!(
        stream,
        "HTTP/1.1 {status}\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",
        body.len()
    )
}

fn handle(
    mut stream: UnixStream,
    settings: &Settings,
    sender: &SyncSender<String>,
) -> Result<(), String> {
    stream
        .set_read_timeout(Some(Duration::from_secs(10)))
        .map_err(|error| error.to_string())?;
    let mut request_data = Vec::new();
    let mut buffer = [0u8; 8192];
    let mut header_end = None;
    let mut expected = 0usize;

    loop {
        let count = stream
            .read(&mut buffer)
            .map_err(|error| error.to_string())?;
        if count == 0 {
            break;
        }
        request_data.extend_from_slice(&buffer[..count]);
        if request_data.len() > MAX_BODY + 16384 {
            let _ = respond(&mut stream, "413 Payload Too Large", "{}");
            return Ok(());
        }
        if header_end.is_none() {
            if let Some(position) = request_data
                .windows(4)
                .position(|window| window == b"\r\n\r\n")
            {
                header_end = Some(position + 4);
                let head = String::from_utf8_lossy(&request_data[..position]);
                expected = match header(&head, "content-length").unwrap_or("0").parse::<usize>() {
                    Ok(length) if length <= MAX_BODY => length,
                    _ => {
                        let _ = respond(&mut stream, "413 Payload Too Large", "{}");
                        return Ok(());
                    }
                };
            }
        }
        if header_end
            .map(|end| request_data.len() >= end + expected)
            .unwrap_or(false)
        {
            break;
        }
    }

    let Some(end) = header_end else {
        let _ = respond(&mut stream, "400 Bad Request", "{}");
        return Ok(());
    };
    let head = String::from_utf8_lossy(&request_data[..end - 4]);
    let first = head.lines().next().unwrap_or("");
    let (method, path) = match first.split_whitespace().collect::<Vec<_>>().as_slice() {
        [method, path, _] => (*method, *path),
        _ => {
            let _ = respond(&mut stream, "400 Bad Request", "{}");
            return Ok(());
        }
    };

    if method == "GET" && path == "/healthz/readiness" {
        let _ = respond(&mut stream, "200 OK", "{\"ready\":true}");
        return Ok(());
    }
    if method != "POST" || path != "/webhook" {
        let _ = respond(&mut stream, "404 Not Found", "{}");
        return Ok(());
    }

    let source = header(&head, "x-forwarded-for")
        .and_then(|value| value.rsplit(',').next())
        .map(str::trim)
        .and_then(|value| value.parse::<std::net::IpAddr>().ok());
    if !source
        .map(|ip| {
            settings
                .webhook_allowed_ips
                .iter()
                .any(|allowed| ip_allowed(ip, allowed))
        })
        .unwrap_or(false)
    {
        let _ = respond(&mut stream, "403 Forbidden", "{}");
        return Ok(());
    }
    if expected > MAX_BODY || request_data.len() < end + expected {
        let _ = respond(&mut stream, "400 Bad Request", "{}");
        return Ok(());
    }

    let body = String::from_utf8_lossy(&request_data[end..end + expected]).to_string();
    let record = jq(
        &body,
        "(.data.conversation // .conversation // .data // .) as $conversation | $conversation + {message: (.data.message // .message // $conversation.message)}",
        &[],
    )?;
    match sender.try_send(record) {
        Ok(()) => {
            let _ = respond(&mut stream, "200 OK", "{\"accepted\":true}");
        }
        Err(_) => {
            let _ = respond(&mut stream, "503 Service Unavailable", "{}");
        }
    }
    Ok(())
}

fn serve(settings: &Settings, credentials: &Credentials) -> Result<(), String> {
    fs::create_dir_all(&settings.state_dir).map_err(|error| error.to_string())?;
    if settings.socket_path.exists() {
        fs::remove_file(&settings.socket_path).map_err(|error| error.to_string())?;
    }
    let listener = UnixListener::bind(&settings.socket_path)
        .map_err(|error| format!("could not bind webhook socket: {error}"))?;
    fs::set_permissions(&settings.socket_path, fs::Permissions::from_mode(0o660))
        .map_err(|error| error.to_string())?;
    let (sender, receiver) = std::sync::mpsc::sync_channel::<String>(256);
    let worker_settings = settings.clone();
    let worker_credentials = credentials.clone();

    std::thread::spawn(move || {
        for record in receiver {
            if let Err(error) = sync_record(&worker_settings, &worker_credentials, &record) {
                eprintln!("webhook synchronization failed: {error}");
            }
        }
    });

    for stream in listener.incoming() {
        match stream {
            Ok(stream) => {
                if let Err(error) = handle(stream, settings, &sender) {
                    eprintln!("webhook request failed: {error}");
                }
            }
            Err(error) => eprintln!("webhook accept failed: {error}"),
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::{check_pancake_success, header, ip_allowed, setting, uri};

    #[test]
    fn flags_have_no_defaults() {
        assert!(setting(&[], "--socket-path").is_err());
        assert!(setting(&["--socket-path".into()], "--socket-path").is_err());
        assert!(setting(&["--socket-path".into(), "--state-dir".into()], "--socket-path").is_err());
    }

    #[test]
    fn api_failure_is_not_treated_as_success() {
        assert!(check_pancake_success(r#"{"success":false}"#).is_err());
        assert!(check_pancake_success(r#"{"success":true}"#).is_ok());
    }

    #[test]
    fn uri_encodes_query_values() {
        assert_eq!(uri("a b/c"), "a%20b%2Fc");
    }

    #[test]
    fn ip_allowlist_matches_addresses_and_networks() {
        assert!(ip_allowed("203.171.22.6".parse().unwrap(), "203.171.22.0/24"));
        assert!(!ip_allowed("203.171.23.6".parse().unwrap(), "203.171.22.0/24"));
        assert!(ip_allowed("2001:db8::1".parse().unwrap(), "2001:db8::/32"));
    }

    #[test]
    fn header_lookup_is_case_insensitive() {
        assert_eq!(
            header("Host: local\r\nauthorization: Bearer x\r\n", "Authorization"),
            Some("Bearer x")
        );
    }
}

fn run() -> Result<(), String> {
    let mut args = env::args().skip(1);
    let mode = args.next().ok_or_else(|| "missing mode: serve or repair".to_owned())?;
    let args: Vec<String> = args.collect();
    let settings = Settings {
        credentials: PathBuf::from(setting(&args, "--credentials")?),
        pancake_url: setting(&args, "--pancake-url")?,
        frappe_url: setting(&args, "--frappe-url")?,
        doctype: setting(&args, "--doctype")?,
        external_id_field: setting(&args, "--external-id-field")?,
        socket_path: PathBuf::from(setting(&args, "--socket-path")?),
        state_dir: PathBuf::from(setting(&args, "--state-dir")?),
        webhook_allowed_ips: setting(&args, "--webhook-allowed-ips")?
            .split(',')
            .map(str::to_owned)
            .collect(),
    };
    let credentials = read_credentials(&settings.credentials)?;
    match mode.as_str() {
        "serve" => serve(&settings, &credentials),
        "repair" => repair(&settings, &credentials),
        _ => Err("expected mode: serve or repair".to_owned()),
    }
}

fn main() {
    if let Err(error) = run() {
        eprintln!("{error}");
        std::process::exit(1);
    }
}
