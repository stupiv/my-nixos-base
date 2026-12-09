use hmac::{Hmac, Mac};
use sha1::Sha1;
use std::io::{BufRead, BufReader, Read, Write};
use std::os::unix::fs::PermissionsExt;
use std::os::unix::net::{UnixListener, UnixStream};
use std::process::{Command, Stdio};
use std::sync::Arc;
use std::time::{SystemTime, UNIX_EPOCH};

type HmacSha1 = Hmac<Sha1>;

struct Args {
    socket: String,
    room_id: String,
    curl: String,
}

struct Shared {
    args: Args,
    totp_key: Vec<u8>,
    username: String,
    password: String,
    homeserver: String,
}

fn parse_args() -> Args {
    let mut socket = None;
    let mut room_id = None;
    let mut curl = None;
    let mut it = std::env::args().skip(1);
    while let Some(arg) = it.next() {
        match arg.as_str() {
            "--socket" => socket = it.next(),
            "--room-id" => room_id = it.next(),
            "--curl" => curl = it.next(),
            _ => {}
        }
    }
    Args {
        socket: socket.expect("--socket is required"),
        room_id: room_id.expect("--room-id is required"),
        curl: curl.expect("--curl is required"),
    }
}

fn read_credential(name: &str) -> String {
    let dir = std::env::var("CREDENTIALS_DIRECTORY").expect("CREDENTIALS_DIRECTORY not set");
    let path = std::path::Path::new(&dir).join(name);
    std::fs::read_to_string(&path)
        .unwrap_or_else(|err| panic!("failed to read credential {}: {}", name, err))
        .trim()
        .to_string()
}

fn base32_decode(input: &str) -> Option<Vec<u8>> {
    let cleaned: String = input
        .chars()
        .filter(|c| !c.is_whitespace() && *c != '=')
        .map(|c| c.to_ascii_uppercase())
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
        let t = now as i64 + skew * 30;
        if t < 0 {
            continue;
        }
        let expected = totp(key, t as u64, 30, 6);
        if constant_time_eq::constant_time_eq(expected.as_bytes(), code.as_bytes()) {
            return true;
        }
    }
    false
}

fn json_string(input: &str) -> String {
    let mut out = String::with_capacity(input.len() + 2);
    out.push('"');
    for c in input.chars() {
        match c {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            c if (c as u32) < 0x20 => out.push_str(&format!("\\u{:04x}", c as u32)),
            c => out.push(c),
        }
    }
    out.push('"');
    out
}

fn extract_json_string(json: &str, key: &str) -> Option<String> {
    let pattern = format!("\"{}\"", key);
    let key_pos = json.find(&pattern)?;
    let rest = &json[key_pos + pattern.len()..];
    let colon_pos = rest.find(':')?;
    let rest = rest[colon_pos + 1..].trim_start();
    let mut chars = rest.chars();
    if chars.next() != Some('"') {
        return None;
    }
    let mut out = String::new();
    while let Some(c) = chars.next() {
        match c {
            '"' => return Some(out),
            '\\' => match chars.next() {
                Some('"') => out.push('"'),
                Some('\\') => out.push('\\'),
                Some('/') => out.push('/'),
                Some('n') => out.push('\n'),
                Some('r') => out.push('\r'),
                Some('t') => out.push('\t'),
                Some(other) => out.push(other),
                None => return None,
            },
            c => out.push(c),
        }
    }
    None
}

fn percent_encode(input: &str) -> String {
    let mut out = String::new();
    for b in input.bytes() {
        let c = b as char;
        if c.is_ascii_alphanumeric() || matches!(c, '-' | '_' | '.' | '~') {
            out.push(c);
        } else {
            out.push_str(&format!("%{:02X}", b));
        }
    }
    out
}

fn run_curl(curl_bin: &str, args: &[&str], body: Option<&str>) -> Result<(u16, String), String> {
    let mut cmd = Command::new(curl_bin);
    cmd.args(args);
    cmd.arg("-sS").arg("-w").arg("\n%{http_code}");
    cmd.stdin(Stdio::piped());
    cmd.stdout(Stdio::piped());
    cmd.stderr(Stdio::piped());
    let mut child = cmd.spawn().map_err(|e| e.to_string())?;
    if let Some(b) = body {
        child
            .stdin
            .take()
            .unwrap()
            .write_all(b.as_bytes())
            .map_err(|e| e.to_string())?;
    } else {
        drop(child.stdin.take());
    }
    let output = child.wait_with_output().map_err(|e| e.to_string())?;
    if !output.status.success() {
        return Err(String::from_utf8_lossy(&output.stderr).to_string());
    }
    let stdout = String::from_utf8_lossy(&output.stdout).to_string();
    let (body_part, status_part) = stdout
        .rsplit_once('\n')
        .ok_or_else(|| "malformed curl output".to_string())?;
    let status: u16 = status_part
        .trim()
        .parse()
        .map_err(|_| "bad http status code from curl".to_string())?;
    Ok((status, body_part.to_string()))
}

fn send_matrix_message(shared: &Shared, message: &str) -> Result<String, String> {
    let homeserver = shared.homeserver.trim().trim_end_matches('/');

    let login_url = format!("{}/_matrix/client/v3/login", homeserver);
    let login_body = format!(
        "{{\"type\":\"m.login.password\",\"identifier\":{{\"type\":\"m.id.user\",\"user\":{}}},\"password\":{}}}",
        json_string(shared.username.trim()),
        json_string(shared.password.trim()),
    );
    let (status, body) = run_curl(
        &shared.args.curl,
        &[
            "-X",
            "POST",
            &login_url,
            "-H",
            "Content-Type: application/json",
            "--data-binary",
            "@-",
        ],
        Some(&login_body),
    )?;
    if !(200..300).contains(&status) {
        return Err(format!("matrix login failed: {} {}", status, body));
    }
    let token =
        extract_json_string(&body, "access_token").ok_or("no access_token in login response")?;

    let txn_id = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_nanos();
    let send_url = format!(
        "{}/_matrix/client/v3/rooms/{}/send/m.room.message/{}",
        homeserver,
        percent_encode(&shared.args.room_id),
        txn_id,
    );
    let send_body = format!(
        "{{\"msgtype\":\"m.text\",\"body\":{}}}",
        json_string(message)
    );
    let auth_header = format!("Authorization: Bearer {}", token);
    let (status, body) = run_curl(
        &shared.args.curl,
        &[
            "-X",
            "PUT",
            &send_url,
            "-H",
            "Content-Type: application/json",
            "-H",
            &auth_header,
            "--data-binary",
            "@-",
        ],
        Some(&send_body),
    )?;
    if !(200..300).contains(&status) {
        return Err(format!("matrix send failed: {} {}", status, body));
    }
    extract_json_string(&body, "event_id").ok_or_else(|| "no event_id in send response".to_string())
}

fn read_http_request(
    stream: &UnixStream,
) -> Option<(String, String, Vec<(String, String)>, Vec<u8>)> {
    let mut reader = BufReader::new(stream.try_clone().ok()?);
    let mut request_line = String::new();
    if reader.read_line(&mut request_line).ok()? == 0 {
        return None;
    }
    let mut parts = request_line.split_whitespace();
    let method = parts.next()?.to_string();
    let path = parts.next()?.to_string();

    let mut headers = Vec::new();
    let mut content_length: usize = 0;
    loop {
        let mut line = String::new();
        reader.read_line(&mut line).ok()?;
        let trimmed = line.trim_end_matches(['\r', '\n']);
        if trimmed.is_empty() {
            break;
        }
        if let Some((k, v)) = trimmed.split_once(':') {
            let k = k.trim().to_string();
            let v = v.trim().to_string();
            if k.eq_ignore_ascii_case("content-length") {
                content_length = v.parse().unwrap_or(0);
            }
            headers.push((k, v));
        }
    }

    let mut body = vec![0u8; content_length];
    if content_length > 0 {
        reader.read_exact(&mut body).ok()?;
    }
    Some((method, path, headers, body))
}

fn write_http_response(stream: &mut UnixStream, status: u16, reason: &str, body: &[u8]) {
    let header = format!(
        "HTTP/1.1 {} {}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
        status,
        reason,
        body.len()
    );
    let _ = stream.write_all(header.as_bytes());
    let _ = stream.write_all(body);
}

fn handle_connection(stream: &mut UnixStream, shared: &Shared) {
    let (method, path, headers, body) = match read_http_request(stream) {
        Some(v) => v,
        None => return,
    };

    if method == "GET" && path == "/healthz" {
        write_http_response(stream, 200, "OK", b"ok");
        return;
    }

    if method != "POST" || path != "/send" {
        write_http_response(stream, 404, "Not Found", b"not found");
        return;
    }

    let code = headers
        .iter()
        .find(|(k, _)| k.eq_ignore_ascii_case("x-totp-code"))
        .map(|(_, v)| v.clone())
        .unwrap_or_default();
    let now = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_secs();
    if shared.totp_key.is_empty() || !verify_totp(&shared.totp_key, code.trim(), now) {
        write_http_response(stream, 401, "Unauthorized", b"invalid totp code");
        return;
    }

    let message = String::from_utf8_lossy(&body).trim().to_string();
    if message.is_empty() {
        write_http_response(stream, 400, "Bad Request", b"empty message");
        return;
    }

    match send_matrix_message(shared, &message) {
        Ok(event_id) => write_http_response(stream, 200, "OK", event_id.as_bytes()),
        Err(err) => {
            eprintln!("failed to send matrix message: {}", err);
            write_http_response(stream, 502, "Bad Gateway", b"failed to send matrix message");
        }
    }
}

fn main() {
    let args = parse_args();
    let totp_secret = read_credential("totp-secret");
    let username = read_credential("matrix-username");
    let password = read_credential("matrix-password");
    let homeserver = read_credential("matrix-homeserver");

    let totp_key = base32_decode(&totp_secret).unwrap_or_default();
    if totp_key.is_empty() {
        eprintln!("totp-secret credential is empty or not valid base32");
        std::process::exit(1);
    }

    let _ = std::fs::remove_file(&args.socket);
    let listener = UnixListener::bind(&args.socket).unwrap_or_else(|err| {
        eprintln!("failed to bind {}: {}", args.socket, err);
        std::process::exit(1);
    });
    let _ = std::fs::set_permissions(&args.socket, std::fs::Permissions::from_mode(0o770));

    let shared = Arc::new(Shared {
        args,
        totp_key,
        username,
        password,
        homeserver,
    });

    for stream in listener.incoming() {
        if let Ok(mut stream) = stream {
            let shared = Arc::clone(&shared);
            std::thread::spawn(move || handle_connection(&mut stream, &shared));
        }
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
    fn json_helpers_round_trip() {
        let body = format!("{{\"access_token\":{}}}", json_string("abc\"def"));
        assert_eq!(extract_json_string(&body, "access_token").unwrap(), "abc\"def");
    }

    #[test]
    fn percent_encode_matrix_room_id() {
        assert_eq!(percent_encode("!abc:example.org"), "%21abc%3Aexample.org");
    }
}
