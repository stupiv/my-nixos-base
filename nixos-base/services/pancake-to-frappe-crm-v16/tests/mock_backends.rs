use std::fs;
use std::io::{Read, Write};
use std::net::{TcpListener, TcpStream};
use std::os::unix::net::UnixStream;
use std::path::PathBuf;
use std::process::{Child, Command, Stdio};
use std::sync::mpsc::{self, Receiver};
use std::thread::{self, JoinHandle};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

const BINARY: &str = env!("CARGO_BIN_EXE_pancake-to-frappe-crm-v16");

fn temp_dir(label: &str) -> PathBuf {
    let id = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_nanos();
    let path = std::env::temp_dir().join(format!("{label}-{}-{id}", std::process::id()));
    fs::create_dir_all(&path).unwrap();
    path
}

fn credentials(directory: &PathBuf) {
    for (name, value) in [
        ("pancake-page-id", "page-1"),
        ("pancake-page-access-token", "page-token"),
        ("frappe-api-key", "frappe-key"),
        ("frappe-api-secret", "frappe-secret"),
    ] {
        fs::write(directory.join(name), value).unwrap();
    }
}

fn read_request(stream: &mut impl Read) -> String {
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

fn respond_status(stream: &mut impl Write, status: u16, reason: &str, body: &str) {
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

fn respond(stream: &mut impl Write, body: &str) {
    respond_status(stream, 200, "OK", body);
}

fn mock_frappe() -> (String, Receiver<String>, JoinHandle<()>) {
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

fn mock_frappe_reuses_customer() -> (String, Receiver<String>, JoinHandle<()>) {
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

fn mock_frappe_duplicate_cutoff() -> (String, Receiver<String>, JoinHandle<()>) {
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let address = listener.local_addr().unwrap();
    let (sender, receiver) = mpsc::channel();
    let worker = thread::spawn(move || {
        for index in 0..4 {
            let (mut stream, _) = listener.accept().unwrap();
            let request = read_request(&mut stream);
            sender.send(request).unwrap();
            let response = match index {
                0 => r#"{"data":[{"name":"CRM-LEAD-OLD","custom_pancake_date_received":"2025-01-10"}]}"#,
                1 => r#"{"data":{"name":"CRM-LEAD-NEW"}}"#,
                2 => r#"{"data":[{"name":"CRM-LEAD-RECENT","custom_pancake_date_received":"2025-06-01"}]}"#,
                _ => r#"{"data":{"name":"CRM-LEAD-RECENT"}}"#,
            };
            respond(&mut stream, response);
        }
    });
    (format!("http://{address}"), receiver, worker)
}

fn mock_frappe_retrying_lookup() -> (String, Receiver<String>, JoinHandle<()>) {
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

fn mock_failing_frappe() -> (String, Receiver<String>, JoinHandle<()>) {
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let address = listener.local_addr().unwrap();
    let (sender, receiver) = mpsc::channel();
    let worker = thread::spawn(move || {
        let (mut stream, _) = listener.accept().unwrap();
        sender.send(read_request(&mut stream)).unwrap();
        respond_status(&mut stream, 500, "Internal Server Error", "{}");
    });
    (format!("http://{address}"), receiver, worker)
}

fn mock_duplicate_frappe() -> (String, Receiver<String>, JoinHandle<()>) {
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

fn mock_matrix(path: &PathBuf) -> (Receiver<String>, JoinHandle<()>) {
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

fn credentials_and_args(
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
        "--duplicate-older-than".to_owned(),
        "0000-01-01".to_owned(),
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

fn start_service(args: &[String]) -> Child {
    Command::new(BINARY)
        .arg("serve")
        .args(args)
        .env("NO_PROXY", "localhost,127.0.0.1,::1")
        .env("no_proxy", "localhost,127.0.0.1,::1")
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .unwrap()
}

fn wait_for_socket(path: &PathBuf, child: &mut Child) {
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

fn webhook_request(path: &PathBuf, source_ip: &str, body: &str) -> String {
    webhook_request_with_ips(path, source_ip, source_ip, body)
}

fn webhook_request_with_ips(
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

#[test]
fn webhook_uses_cloudflare_ip_header_and_rejects_spoofed_forwarded_for() {
    let directory = temp_dir("pancake-webhook-test");
    let (frappe_url, frappe_requests, frappe_worker) = mock_frappe();
    let args = credentials_and_args(
        &directory,
        &frappe_url,
        "https://pancake.invalid/api/public_api/v2",
    );
    let socket_path = directory.join("webhook.sock");
    let mut child = start_service(&args);
    wait_for_socket(&socket_path, &mut child);

    let body = r#"{
        "event_type":"messaging",
        "data":{
            "conversation":{"id":"conversation-1","customer_id":"customer-1","from":{"name":"Ada Lovelace"}},
            "message":{"from":{"name":"Ada Lovelace"},"inserted_at":"2024-12-25T11:06:07.000000"}
        }
    }"#;
    assert!(webhook_request_with_ips(&socket_path, "203.171.22.6", "203.171.22.6", body)
        .starts_with("HTTP/1.1 200 OK"));
    assert!(webhook_request_with_ips(&socket_path, "198.51.100.10", "198.51.100.10", body)
        .starts_with("HTTP/1.1 403 Forbidden"));
    assert!(webhook_request_with_ips(&socket_path, "198.51.100.10", "203.171.22.6", body)
        .starts_with("HTTP/1.1 403 Forbidden"));

    let lookup = frappe_requests.recv_timeout(Duration::from_secs(5)).unwrap();
    let create = frappe_requests.recv_timeout(Duration::from_secs(5)).unwrap();
    assert!(lookup.starts_with("GET /api/resource/CRM%20Lead?filters="));
    assert!(lookup
        .to_ascii_lowercase()
        .contains("authorization: token frappe-key:frappe-secret"));
    assert!(create.starts_with("POST /api/resource/CRM%20Lead "));
    assert!(create.contains("\"custom_pancake_customer_id\":\"customer-1\""));
    assert!(create.contains("\"custom_pancake_date_received\":\"2024-12-25\""));
    assert!(create.contains("Ada Lovelace"));

    child.kill().unwrap();
    child.wait().unwrap();
    frappe_worker.join().unwrap();
    fs::remove_dir_all(directory).unwrap();
}

#[test]
fn webhook_retries_transient_frappe_lookup_failures() {
    let directory = temp_dir("pancake-request-retry-test");
    let (frappe_url, frappe_requests, frappe_worker) = mock_frappe_retrying_lookup();
    let args = credentials_and_args(
        &directory,
        &frappe_url,
        "https://pancake.invalid/api/public_api/v2",
    );
    let socket_path = directory.join("webhook.sock");
    let mut child = start_service(&args);
    wait_for_socket(&socket_path, &mut child);

    let body = r#"{"data":{"conversation":{"id":"conversation-retry","customer_id":"customer-retry"}}}"#;
    assert!(webhook_request(&socket_path, "203.171.22.6", body).starts_with("HTTP/1.1 200 OK"));

    let first_lookup = frappe_requests.recv_timeout(Duration::from_secs(5)).unwrap();
    let retried_lookup = frappe_requests.recv_timeout(Duration::from_secs(5)).unwrap();
    let create = frappe_requests.recv_timeout(Duration::from_secs(5)).unwrap();
    assert!(first_lookup.starts_with("GET /api/resource/CRM%20Lead?filters="));
    assert!(retried_lookup.starts_with("GET /api/resource/CRM%20Lead?filters="));
    assert!(create.starts_with("POST /api/resource/CRM%20Lead "));

    child.kill().unwrap();
    child.wait().unwrap();
    frappe_worker.join().unwrap();
    fs::remove_dir_all(directory).unwrap();
}

#[test]
fn webhook_reuses_one_lead_for_multiple_conversations_from_the_same_customer() {
    let directory = temp_dir("pancake-customer-dedup-test");
    let (frappe_url, frappe_requests, frappe_worker) = mock_frappe_reuses_customer();
    let args = credentials_and_args(
        &directory,
        &frappe_url,
        "https://pancake.invalid/api/public_api/v2",
    );
    let socket_path = directory.join("webhook.sock");
    let mut child = start_service(&args);
    wait_for_socket(&socket_path, &mut child);

    let first = r#"{"data":{"conversation":{"id":"conversation-1","customer_id":"customer-1","page_customer":{"name":"Ada Lovelace","phone_number":"555-0100"}},"message":{"inserted_at":"2025-01-10T09:00:00"}}}"#;
    let second = r#"{"data":{"conversation":{"id":"conversation-2","customer_id":"customer-1","page_customer":{"name":"Ada Lovelace","phone_number":"555-0200"}},"message":{"inserted_at":"2025-01-11T09:00:00"}}}"#;
    assert!(webhook_request(&socket_path, "203.171.22.6", first).starts_with("HTTP/1.1 200 OK"));
    assert!(webhook_request(&socket_path, "203.171.22.6", second).starts_with("HTTP/1.1 200 OK"));

    let lookup = frappe_requests.recv_timeout(Duration::from_secs(5)).unwrap();
    let create = frappe_requests.recv_timeout(Duration::from_secs(5)).unwrap();
    let second_lookup = frappe_requests.recv_timeout(Duration::from_secs(5)).unwrap();
    let update = frappe_requests.recv_timeout(Duration::from_secs(5)).unwrap();

    assert!(lookup.starts_with("GET /api/resource/CRM%20Lead?filters="));
    assert!(create.starts_with("POST /api/resource/CRM%20Lead "));
    assert!(create.contains("\"custom_pancake_customer_id\":\"customer-1\""));
    assert!(create.contains("\"custom_pancake_date_received\":\"2025-01-10\""));
    assert!(create.contains("\"mobile_no\":\"555-0100\""));
    assert!(second_lookup.starts_with("GET /api/resource/CRM%20Lead?filters="));
    assert!(second_lookup.contains("custom_pancake_customer_id"));
    assert!(second_lookup.contains("customer-1"));
    assert!(update.starts_with("PUT /api/resource/CRM%20Lead/CRM-LEAD-1 "));
    assert!(update.contains("\"custom_pancake_customer_id\":\"customer-1\""));
    assert!(update.contains("\"mobile_no\":\"555-0200\""));
    assert!(!update.contains("custom_pancake_date_received"));

    child.kill().unwrap();
    child.wait().unwrap();
    frappe_worker.join().unwrap();
    fs::remove_dir_all(directory).unwrap();
}

#[test]
fn webhook_duplicates_leads_received_before_the_configured_cutoff() {
    let directory = temp_dir("pancake-duplicate-cutoff-test");
    let (frappe_url, frappe_requests, frappe_worker) = mock_frappe_duplicate_cutoff();
    let mut args = credentials_and_args(
        &directory,
        &frappe_url,
        "https://pancake.invalid/api/public_api/v2",
    );
    let cutoff = args.iter().position(|arg| arg == "--duplicate-older-than").unwrap() + 1;
    args[cutoff] = "2025-06-01".to_owned();
    let socket_path = directory.join("webhook.sock");
    let mut child = start_service(&args);
    wait_for_socket(&socket_path, &mut child);

    let older = r#"{"data":{"conversation":{"id":"conversation-old","customer_id":"customer-old","page_customer":{"name":"Ada Lovelace"}},"message":{"inserted_at":"2025-01-10T09:00:00"}}}"#;
    let recent = r#"{"data":{"conversation":{"id":"conversation-recent","customer_id":"customer-recent","page_customer":{"name":"Grace Hopper"}},"message":{"inserted_at":"2025-06-01T09:00:00"}}}"#;
    assert!(webhook_request(&socket_path, "203.171.22.6", older).starts_with("HTTP/1.1 200 OK"));
    assert!(webhook_request(&socket_path, "203.171.22.6", recent).starts_with("HTTP/1.1 200 OK"));

    let older_lookup = frappe_requests.recv_timeout(Duration::from_secs(5)).unwrap();
    let create = frappe_requests.recv_timeout(Duration::from_secs(5)).unwrap();
    let recent_lookup = frappe_requests.recv_timeout(Duration::from_secs(5)).unwrap();
    let update = frappe_requests.recv_timeout(Duration::from_secs(5)).unwrap();

    assert!(older_lookup.starts_with("GET /api/resource/CRM%20Lead?filters="));
    assert!(create.starts_with("POST /api/resource/CRM%20Lead "));
    assert!(create.contains("\"custom_pancake_customer_id\":\"customer-old\""));
    assert!(create.contains("\"custom_pancake_date_received\":\"2025-01-10\""));
    assert!(recent_lookup.starts_with("GET /api/resource/CRM%20Lead?filters="));
    assert!(update.starts_with("PUT /api/resource/CRM%20Lead/CRM-LEAD-RECENT "));
    assert!(update.contains("\"custom_pancake_customer_id\":\"customer-recent\""));
    assert!(!update.contains("custom_pancake_date_received"));

    child.kill().unwrap();
    child.wait().unwrap();
    frappe_worker.join().unwrap();
    fs::remove_dir_all(directory).unwrap();
}

#[test]
fn webhook_rejects_duplicate_frappe_external_ids() {
    let directory = temp_dir("pancake-duplicate-test");
    let (frappe_url, frappe_requests, frappe_worker) = mock_duplicate_frappe();
    let matrix_socket = directory.join("matrix.sock");
    let (matrix_requests, matrix_worker) = mock_matrix(&matrix_socket);
    let args = credentials_and_args(
        &directory,
        &frappe_url,
        "https://pancake.invalid/api/public_api/v2",
    );
    let socket_path = directory.join("webhook.sock");
    let mut child = start_service(&args);
    wait_for_socket(&socket_path, &mut child);

    let body = r#"{"data":{"conversation":{"id":"conversation-duplicate","customer_id":"customer-duplicate"}}}"#;
    assert!(webhook_request(&socket_path, "203.171.22.6", body).starts_with("HTTP/1.1 200 OK"));

    let lookup = frappe_requests.recv_timeout(Duration::from_secs(5)).unwrap();
    assert!(lookup.contains("limit_page_length=2"));
    let matrix_request = matrix_requests.recv_timeout(Duration::from_secs(5)).unwrap();
    assert!(matrix_request.starts_with("POST /send HTTP/1.1"));
    assert!(matrix_request.contains("multiple CRM Lead records use custom_pancake_customer_id value customer-duplicate"));

    child.kill().unwrap();
    child.wait().unwrap();
    frappe_worker.join().unwrap();
    matrix_worker.join().unwrap();
    fs::remove_dir_all(directory).unwrap();
}

#[test]
fn webhook_sync_failure_is_sent_to_message_to_matrix() {
    let directory = temp_dir("pancake-matrix-alert-test");
    let (frappe_url, frappe_requests, frappe_worker) = mock_failing_frappe();
    let matrix_socket = directory.join("matrix.sock");
    let (matrix_requests, matrix_worker) = mock_matrix(&matrix_socket);
    let args = credentials_and_args(
        &directory,
        &frappe_url,
        "https://pancake.invalid/api/public_api/v2",
    );
    let socket_path = directory.join("webhook.sock");
    let mut child = start_service(&args);
    wait_for_socket(&socket_path, &mut child);

    let body = r#"{"data":{"conversation":{"id":"conversation-error","customer_id":"customer-error"}}}"#;
    assert!(webhook_request(&socket_path, "203.171.22.6", body).starts_with("HTTP/1.1 200 OK"));
    let frappe_request = frappe_requests.recv_timeout(Duration::from_secs(5)).unwrap();
    assert!(frappe_request.starts_with("GET /api/resource/CRM%20Lead?filters="));

    let matrix_request = matrix_requests.recv_timeout(Duration::from_secs(5)).unwrap();
    assert!(matrix_request.starts_with("POST /send HTTP/1.1"));
    assert!(matrix_request.to_ascii_lowercase().contains("x-totp-code:"));
    assert!(matrix_request.contains("Pancake to Frappe CRM v16 synchronization failed"));
    let queued_events = fs::read_dir(directory.join("state/queue"))
        .unwrap()
        .filter_map(Result::ok)
        .map(|entry| entry.file_name().to_string_lossy().into_owned())
        .collect::<Vec<_>>();
    assert!(queued_events.iter().any(|name| name.starts_with("retry-") && name.ends_with(".json")));

    child.kill().unwrap();
    child.wait().unwrap();
    frappe_worker.join().unwrap();
    matrix_worker.join().unwrap();
    fs::remove_dir_all(directory).unwrap();
}

#[test]
fn repair_uses_mock_backends_and_persists_incremental_cursor() {
    let directory = temp_dir("pancake-repair-test");
    fs::create_dir_all(directory.join("state")).unwrap();
    fs::write(directory.join("state/cursor"), "12345").unwrap();
    let pancake_listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let pancake_address = pancake_listener.local_addr().unwrap();
    let (pancake_sender, pancake_receiver) = mpsc::channel();
    let pancake_worker = thread::spawn(move || {
        let (mut stream, _) = pancake_listener.accept().unwrap();
        pancake_sender.send(read_request(&mut stream)).unwrap();
        respond(
            &mut stream,
            r#"{
                "success":true,
                "conversations":[{
                    "id":"conversation-2",
                    "customer_id":"customer-2",
                    "inserted_at":"2025-02-01T00:00:00.000000",
                    "page_customer":{"name":"Grace Hopper"},
                    "recent_phone_numbers":[{"phone_number":"555-0100"}]
                },{
                    "id":"conversation-3",
                    "customer_id":"customer-2",
                    "inserted_at":"2025-01-05T08:00:00",
                    "page_customer":{"name":"Grace Hopper"},
                    "recent_phone_numbers":[{"phone_number":"555-0200"}]
                }]
            }"#,
        );
    });
    let (frappe_url, frappe_requests, frappe_worker) = mock_frappe_reuses_customer();
    let pancake_url = format!("http://{pancake_address}/api/public_api/v2");
    let args = credentials_and_args(&directory, &frappe_url, &pancake_url);
    let output = Command::new(BINARY)
        .arg("repair")
        .args(args)
        .output()
        .unwrap();
    assert!(
        output.status.success(),
        "{}",
        String::from_utf8_lossy(&output.stderr)
    );
    let cursor = fs::read_to_string(directory.join("state/cursor"))
        .unwrap()
        .parse::<u64>()
        .unwrap();
    assert!(cursor > 12345);

    let pancake_request = pancake_receiver.recv_timeout(Duration::from_secs(5)).unwrap();
    assert!(pancake_request.contains(concat!(
        "GET /api/public_api/v2/pages/page-1/conversations?since=12285&",
        "order_by=updated_at&page_access_token=page-token"
    )));
    let _ = frappe_requests.recv_timeout(Duration::from_secs(5)).unwrap();
    let create = frappe_requests.recv_timeout(Duration::from_secs(5)).unwrap();
    assert!(create.contains("\"custom_pancake_customer_id\":\"customer-2\""));
    assert!(create.contains("\"custom_pancake_date_received\":\"2025-02-01\""));
    assert!(create.contains("Grace Hopper"));
    assert!(create.contains("555-0100"));
    let update_lookup = frappe_requests.recv_timeout(Duration::from_secs(5)).unwrap();
    let update = frappe_requests.recv_timeout(Duration::from_secs(5)).unwrap();
    assert!(update_lookup.starts_with("GET /api/resource/CRM%20Lead?filters="));
    assert!(update.starts_with("PUT /api/resource/CRM%20Lead/CRM-LEAD-1 "));
    assert!(update.contains("\"custom_pancake_date_received\":\"2025-01-05\""));
    assert!(update.contains("\"mobile_no\":\"555-0200\""));

    pancake_worker.join().unwrap();
    frappe_worker.join().unwrap();
    fs::remove_dir_all(directory).unwrap();
}
