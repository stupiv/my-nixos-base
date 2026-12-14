#![allow(dead_code)]

use std::fs;
use std::io::{Read, Write};
use std::net::TcpListener;
use std::os::unix::net::UnixStream;
use std::path::PathBuf;
use std::process::{Child, Command, Stdio};
use std::sync::mpsc::{self, Receiver};
use std::thread::{self, JoinHandle};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

pub fn temp_dir(label: &str) -> PathBuf {
    let id = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_nanos();
    let path = std::env::temp_dir().join(format!("{label}-{}-{id}", std::process::id()));
    fs::create_dir_all(&path).unwrap();
    path
}

pub fn credentials(directory: &PathBuf) {
    for (name, value) in [
        ("pancake-page-id", "page-1"),
        ("pancake-page-access-token", "page-token"),
        ("frappe-api-key", "frappe-key"),
        ("frappe-api-secret", "frappe-secret"),
    ] {
        fs::write(directory.join(name), value).unwrap();
    }
}

pub fn date_days_ago(days: u64) -> String {
    let now = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_secs();
    let days = ((now.saturating_sub(days * 86_400)) / 86_400) as i64 + 719_468;
    let era = days.div_euclid(146_097);
    let day_of_era = days.rem_euclid(146_097);
    let year_of_era =
        (day_of_era - day_of_era / 1_460 + day_of_era / 36_524 - day_of_era / 146_096) / 365;
    let day_of_year = day_of_era - (365 * year_of_era + year_of_era / 4 - year_of_era / 100);
    let month_index = (5 * day_of_year + 2) / 153;
    let day = day_of_year - (153 * month_index + 2) / 5 + 1;
    let month = if month_index < 10 { month_index + 3 } else { month_index - 9 };
    let year = year_of_era + era * 400 + i64::from(month <= 2);
    format!("{year:04}-{month:02}-{day:02}")
}

pub fn read_request(stream: &mut impl Read) -> String {
    let mut data = Vec::new();
    let mut buffer = [0u8; 4096];
    let mut expected = None;
    loop {
        let count = stream.read(&mut buffer).unwrap();
        if count == 0 {
            break;
        }
        data.extend_from_slice(&buffer[..count]);
        if expected.is_none() {
            if let Some(end) = data.windows(4).position(|window| window == b"\r\n\r\n") {
                let headers = String::from_utf8_lossy(&data[..end]);
                let content_length = headers
                    .lines()
                    .find_map(|line| {
                        let (name, value) = line.split_once(':')?;
                        name.eq_ignore_ascii_case("content-length")
                            .then(|| value.trim().parse::<usize>().unwrap())
                    })
                    .unwrap_or(0);
                expected = Some(end + 4 + content_length);
            }
        }
        if expected.map(|length| data.len() >= length).unwrap_or(false) {
            break;
        }
    }
    String::from_utf8(data).unwrap()
}

pub fn respond_status(stream: &mut impl Write, status: u16, reason: &str, body: &str) {
    write!(
        stream,
        concat!(
            "HTTP/1.1 {} {}\r\nContent-Type: application/json\r\n",
            "Content-Length: {}\r\nConnection: close\r\n\r\n{}"
        ),
        status,
        reason,
        body.len(),
        body
    )
    .unwrap();
}

pub fn respond(stream: &mut impl Write, body: &str) {
    respond_status(stream, 200, "OK", body);
}

pub fn mock_frappe() -> (String, Receiver<String>, JoinHandle<()>) {
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let address = listener.local_addr().unwrap();
    let (sender, receiver) = mpsc::channel();
    let worker = thread::spawn(move || {
        for index in 0..2 {
            let (mut stream, _) = listener.accept().unwrap();
            let request = read_request(&mut stream);
            sender.send(request.clone()).unwrap();
            if index == 0 {
                respond(&mut stream, r#"{"data":[]}"#);
            } else {
                respond(&mut stream, r#"{"data":{"name":"CRM-LEAD-1"}}"#);
            }
        }
    });
    (format!("http://{address}"), receiver, worker)
}

pub fn mock_frappe_reuses_customer() -> (String, Receiver<String>, JoinHandle<()>) {
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let address = listener.local_addr().unwrap();
    let (sender, receiver) = mpsc::channel();
    let worker = thread::spawn(move || {
        for index in 0..4 {
            let (mut stream, _) = listener.accept().unwrap();
            let request = read_request(&mut stream);
            sender.send(request).unwrap();
            let response = match index {
                0 => r#"{"data":[]}"#,
                1 => r#"{"data":{"name":"CRM-LEAD-1"}}"#,
                2 => r#"{"data":[{"name":"CRM-LEAD-1","custom_pancake_date_received":"2025-01-10"}]}"#,
                _ => r#"{"data":{"name":"CRM-LEAD-1"}}"#,
            };
            respond(&mut stream, response);
        }
    });
    (format!("http://{address}"), receiver, worker)
}

pub fn mock_frappe_duplicate_cutoff() -> (String, Receiver<String>, JoinHandle<()>) {
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let address = listener.local_addr().unwrap();
    let (sender, receiver) = mpsc::channel();
    let worker = thread::spawn(move || {
        let old = date_days_ago(40);
        let recent = date_days_ago(5);
        for index in 0..4 {
            let (mut stream, _) = listener.accept().unwrap();
            let request = read_request(&mut stream);
            sender.send(request).unwrap();
            let response = match index {
                0 => format!(
                    r#"{{"data":[{{"name":"CRM-LEAD-OLD","custom_pancake_date_received":"{old}"}}]}}"#
                ),
                1 => r#"{"data":{"name":"CRM-LEAD-NEW"}}"#.to_owned(),
                2 => format!(
                    r#"{{"data":[{{"name":"CRM-LEAD-RECENT","custom_pancake_date_received":"{recent}"}}]}}"#
                ),
                _ => r#"{"data":{"name":"CRM-LEAD-RECENT"}}"#.to_owned(),
            };
            respond(&mut stream, &response);
        }
    });
    (format!("http://{address}"), receiver, worker)
}

pub fn mock_frappe_retrying_lookup() -> (String, Receiver<String>, JoinHandle<()>) {
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let address = listener.local_addr().unwrap();
    let (sender, receiver) = mpsc::channel();
    let worker = thread::spawn(move || {
        for index in 0..3 {
            let (mut stream, _) = listener.accept().unwrap();
            let request = read_request(&mut stream);
            sender.send(request.clone()).unwrap();
            match index {
                0 => respond_status(&mut stream, 503, "Service Unavailable", "{}"),
                1 => respond(&mut stream, r#"{"data":[]}"#),
                _ => respond(&mut stream, r#"{"data":{"name":"CRM-LEAD-RETRY"}}"#),
            }
        }
    });
    (format!("http://{address}"), receiver, worker)
}

pub fn mock_failing_frappe() -> (String, Receiver<String>, JoinHandle<()>) {
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let address = listener.local_addr().unwrap();
    let (sender, receiver) = mpsc::channel();
    let worker = thread::spawn(move || {
        for _ in 0..4 {
            let (mut stream, _) = listener.accept().unwrap();
            sender.send(read_request(&mut stream)).unwrap();
            respond_status(
                &mut stream,
                500,
                "Internal Server Error",
                r#"{"exception":"frappe.exceptions.ValidationError: CRM Lead validation failed","exc_type":"ValidationError","message":"Email address is already registered"}"#,
            );
        }
    });
    (format!("http://{address}"), receiver, worker)
}

pub fn mock_duplicate_frappe() -> (String, Receiver<String>, JoinHandle<()>) {
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let address = listener.local_addr().unwrap();
    let (sender, receiver) = mpsc::channel();
    let worker = thread::spawn(move || {
        let (mut stream, _) = listener.accept().unwrap();
        let request = read_request(&mut stream);
        sender.send(request).unwrap();
        respond(
            &mut stream,
            r#"{"data":[{"name":"CRM-LEAD-1"},{"name":"CRM-LEAD-2"}]}"#,
        );
    });
    (format!("http://{address}"), receiver, worker)
}

pub fn mock_matrix(path: &PathBuf) -> (Receiver<String>, JoinHandle<()>) {
    use std::os::unix::net::UnixListener;

    let listener = UnixListener::bind(path).unwrap();
    let (sender, receiver) = mpsc::channel();
    let worker = thread::spawn(move || {
        let (mut stream, _) = listener.accept().unwrap();
        let request = read_request(&mut stream);
        respond(&mut stream, r#"{"event_id":"$mock"}"#);
        sender.send(request).unwrap();
    });
    (receiver, worker)
}

pub fn credentials_and_args(
    directory: &PathBuf,
    frappe_url: &str,
    pancake_url: &str,
) -> Vec<String> {
    let matrix_totp_secret = directory.join("matrix-totp-secret");
    credentials(directory);
    fs::write(&matrix_totp_secret, "JBSWY3DPEHPK3PXP\n").unwrap();
    let mut args = Vec::new();
    for (flag, name) in [
        ("--pancake-page-id", "pancake-page-id"),
        ("--pancake-page-access-token", "pancake-page-access-token"),
        ("--frappe-api-key", "frappe-api-key"),
        ("--frappe-api-secret", "frappe-api-secret"),
    ] {
        args.push(flag.to_owned());
        args.push(directory.join(name).to_string_lossy().into_owned());
    }
    args.extend([
        "--pancake-url".to_owned(),
        pancake_url.to_owned(),
        "--frappe-url".to_owned(),
        frappe_url.to_owned(),
        "--doctype".to_owned(),
        "CRM Lead".to_owned(),
        "--external-id-field".to_owned(),
        "custom_pancake_customer_id".to_owned(),
        "--date-received-field".to_owned(),
        "custom_pancake_date_received".to_owned(),
        "--lead-source".to_owned(),
        "Pancake".to_owned(),
        "--duplicate-older-than".to_owned(),
        "36500d".to_owned(),
        "--socket-path".to_owned(),
        directory.join("webhook.sock").to_string_lossy().into_owned(),
        "--state-dir".to_owned(),
        directory.join("state").to_string_lossy().into_owned(),
        "--webhook-allowed-ips".to_owned(),
        "203.171.22.6".to_owned(),
        "--matrix-socket".to_owned(),
        directory.join("matrix.sock").to_string_lossy().into_owned(),
        "--matrix-totp-secret".to_owned(),
        matrix_totp_secret.to_string_lossy().into_owned(),
        "--instance".to_owned(),
        "test".to_owned(),
    ]);
    args
}

pub fn start_service(binary: &str, args: &[String]) -> Child {
    Command::new(binary)
        .args(args)
        .env("NO_PROXY", "localhost,127.0.0.1,::1")
        .env("no_proxy", "localhost,127.0.0.1,::1")
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .unwrap()
}

pub fn wait_for_socket(path: &PathBuf, child: &mut Child) {
    for _ in 0..500 {
        if path.exists() {
            return;
        }
        if let Some(status) = child.try_wait().unwrap() {
            panic!("webhook server exited early: {status}");
        }
        thread::sleep(Duration::from_millis(10));
    }
    panic!("webhook socket did not appear");
}

pub fn webhook_request(path: &PathBuf, source_ip: &str, body: &str) -> String {
    webhook_request_with_ips(path, source_ip, source_ip, body)
}

pub fn webhook_request_with_ips(
    path: &PathBuf,
    connecting_ip: &str,
    forwarded_for: &str,
    body: &str,
) -> String {
    let mut stream = UnixStream::connect(path).unwrap();
    write!(
        stream,
        concat!(
            "POST /webhook HTTP/1.1\r\nHost: localhost\r\n",
            "CF-Connecting-IP: {connecting_ip}\r\n",
            "X-Forwarded-For: {forwarded_for}\r\nContent-Length: {}\r\n",
            "Connection: close\r\n\r\n{body}"
        ),
        body.len(),
        connecting_ip = connecting_ip,
        forwarded_for = forwarded_for,
        body = body
    )
    .unwrap();
    let mut response = String::new();
    stream.read_to_string(&mut response).unwrap();
    response
}
