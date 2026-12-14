use std::fs;
use std::net::TcpListener;
use std::process::Command;
use std::sync::mpsc;
use std::thread;
use std::time::Duration;

const BINARY: &str = env!("CARGO_BIN_EXE_repair");

mod common;

use common::{
    credentials_and_args, date_days_ago, mock_frappe, mock_frappe_reuses_customer, mock_matrix,
    read_request, respond, respond_status, temp_dir,
};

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
                    "id":"conversation-no-phone",
                    "customer_id":"customer-2",
                    "page_customer":{"phone_number":" "},
                    "recent_phone_numbers":[{"phone_number":null}]
                },{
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
    let request_line = pancake_request.lines().next().unwrap();
    assert!(request_line.contains(
        "GET /api/public_api/v2/pages/page-1/conversations?since=12285&until="
    ));
    assert!(request_line.contains("&order_by=updated_at&page_access_token=page-token "));
    let until = request_line
        .split_once("until=")
        .and_then(|(_, query)| query.split('&').next())
        .and_then(|value| value.parse::<u64>().ok())
        .expect("Pancake repair request must include a numeric until timestamp");
    assert!(until >= 12345);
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

#[test]
fn repair_truncates_first_name_to_frappe_character_limit() {
    let directory = temp_dir("pancake-repair-long-first-name-test");
    let pancake_listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let pancake_address = pancake_listener.local_addr().unwrap();
    let pancake_worker = thread::spawn(move || {
        let (mut stream, _) = pancake_listener.accept().unwrap();
        let _ = read_request(&mut stream);
        let long_name = "🙂".repeat(141);
        respond(
            &mut stream,
            &format!(
                r#"{{"success":true,"conversations":[{{"id":"conversation-long-name","customer_id":"customer-long-name","phone":"555-0100","page_customer":{{"name":"{long_name}"}}}}]}}"#
            ),
        );
    });
    let (frappe_url, frappe_requests, frappe_worker) = mock_frappe();
    let pancake_url = format!("http://{pancake_address}/api/public_api/v2");
    let args = credentials_and_args(&directory, &frappe_url, &pancake_url);
    let output = Command::new(BINARY).args(args).output().unwrap();
    assert!(
        output.status.success(),
        "{}",
        String::from_utf8_lossy(&output.stderr)
    );

    let _lookup = frappe_requests.recv_timeout(Duration::from_secs(5)).unwrap();
    let create = frappe_requests.recv_timeout(Duration::from_secs(5)).unwrap();
    let body = create.split_once("\r\n\r\n").unwrap().1;
    let payload: serde_json::Value = serde_json::from_str(body).unwrap();
    assert_eq!(payload["first_name"].as_str().unwrap(), "🙂".repeat(140));

    pancake_worker.join().unwrap();
    frappe_worker.join().unwrap();
    fs::remove_dir_all(directory).unwrap();
}

#[test]
fn repair_updates_phone_number_on_a_lead_that_already_exists() {
    let directory = temp_dir("pancake-repair-existing-lead-phone-test");
    let pancake_listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let pancake_address = pancake_listener.local_addr().unwrap();
    let pancake_worker = thread::spawn(move || {
        let (mut stream, _) = pancake_listener.accept().unwrap();
        let _ = read_request(&mut stream);
        respond(
            &mut stream,
            r#"{
                "success":true,
                "conversations":[{
                    "id":"conversation-phone-updated",
                    "customer_id":"customer-existing",
                    "inserted_at":"2025-02-01T00:00:00",
                    "page_customer":{"name":"Grace Hopper"},
                    "recent_phone_numbers":[{"phone_number":"555-0200"}]
                }]
            }"#,
        );
    });

    let frappe_listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let frappe_address = frappe_listener.local_addr().unwrap();
    let (frappe_sender, frappe_receiver) = mpsc::channel();
    let frappe_worker = thread::spawn(move || {
        for response in [
            r#"{"data":[{"name":"CRM-LEAD-EXISTING","custom_pancake_date_received":"2025-02-01"}]}"#,
            r#"{"data":{"name":"CRM-LEAD-EXISTING"}}"#,
        ] {
            let (mut stream, _) = frappe_listener.accept().unwrap();
            frappe_sender.send(read_request(&mut stream)).unwrap();
            respond(&mut stream, response);
        }
    });

    let pancake_url = format!("http://{pancake_address}/api/public_api/v2");
    let frappe_url = format!("http://{frappe_address}");
    let args = credentials_and_args(&directory, &frappe_url, &pancake_url);
    let output = Command::new(BINARY).args(args).output().unwrap();
    assert!(
        output.status.success(),
        "{}",
        String::from_utf8_lossy(&output.stderr)
    );

    let lookup = frappe_receiver.recv_timeout(Duration::from_secs(5)).unwrap();
    let update = frappe_receiver.recv_timeout(Duration::from_secs(5)).unwrap();
    assert!(lookup.starts_with("GET /api/resource/CRM%20Lead?filters="));
    assert!(lookup.contains("customer-existing"));
    assert!(update.starts_with("PUT /api/resource/CRM%20Lead/CRM-LEAD-EXISTING "));
    assert!(update.contains("\"custom_pancake_customer_id\":\"customer-existing\""));
    assert!(update.contains("\"mobile_no\":\"555-0200\""));
    assert!(!update.starts_with("POST /api/resource/CRM%20Lead "));

    pancake_worker.join().unwrap();
    frappe_worker.join().unwrap();
    fs::remove_dir_all(directory).unwrap();
}

#[test]
fn repair_retries_lookup_after_unique_customer_id_conflict_and_updates_lead() {
    let directory = temp_dir("pancake-repair-delayed-unique-lead-test");
    let pancake_listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let pancake_address = pancake_listener.local_addr().unwrap();
    let pancake_worker = thread::spawn(move || {
        let (mut stream, _) = pancake_listener.accept().unwrap();
        let _ = read_request(&mut stream);
        respond(
            &mut stream,
            r#"{"success":true,"conversations":[{"id":"conversation-raced","customer_id":"customer-raced","inserted_at":"2025-02-01T00:00:00","phone":"555-0100"}]}"#,
        );
    });

    let frappe_listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let frappe_address = frappe_listener.local_addr().unwrap();
    let (frappe_sender, frappe_receiver) = mpsc::channel();
    let frappe_worker = thread::spawn(move || {
        for (index, method) in ["GET", "POST", "GET", "GET", "PUT"]
            .iter()
            .enumerate()
        {
            let (mut stream, _) = frappe_listener.accept().unwrap();
            let request = read_request(&mut stream);
            assert!(request.starts_with(method));
            frappe_sender.send(request).unwrap();
            match index {
                0 | 2 => respond(&mut stream, r#"{"data":[]}"#),
                1 => respond_status(
                    &mut stream,
                    417,
                    "Expectation Failed",
                    r#"{"exc_type":"UniqueValidationError","message":"custom_pancake_customer_id already exists"}"#,
                ),
                3 => respond(
                    &mut stream,
                    r#"{"data":[{"name":"CRM-LEAD-RACED","custom_pancake_date_received":"2025-02-01"}]}"#,
                ),
                _ => respond(&mut stream, r#"{"data":{"name":"CRM-LEAD-RACED"}}"#),
            }
        }
    });

    let pancake_url = format!("http://{pancake_address}/api/public_api/v2");
    let frappe_url = format!("http://{frappe_address}");
    let args = credentials_and_args(&directory, &frappe_url, &pancake_url);
    let output = Command::new(BINARY).args(args).output().unwrap();
    assert!(
        output.status.success(),
        "{}",
        String::from_utf8_lossy(&output.stderr)
    );
    let requests = (0..5)
        .map(|_| frappe_receiver.recv_timeout(Duration::from_secs(5)).unwrap())
        .collect::<Vec<_>>();
    assert!(requests[0].starts_with("GET /api/resource/CRM%20Lead?filters="));
    assert!(requests[1].starts_with("POST /api/resource/CRM%20Lead "));
    assert!(requests[2].starts_with("GET /api/resource/CRM%20Lead?filters="));
    assert!(requests[3].starts_with("GET /api/resource/CRM%20Lead?filters="));
    assert!(requests[4].starts_with("PUT /api/resource/CRM%20Lead/CRM-LEAD-RACED "));
    assert!(requests[4].contains("customer-raced"));

    pancake_worker.join().unwrap();
    frappe_worker.join().unwrap();
    fs::remove_dir_all(directory).unwrap();
}

#[test]
fn repair_reports_pancake_api_error_details() {
    let directory = temp_dir("pancake-repair-error-test");
    fs::create_dir_all(directory.join("state")).unwrap();
    let pancake_listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let pancake_address = pancake_listener.local_addr().unwrap();
    let pancake_worker = thread::spawn(move || {
        let (mut stream, _) = pancake_listener.accept().unwrap();
        let _ = read_request(&mut stream);
        respond(
            &mut stream,
            r#"{
                "success": false,
                "message": "You have reached the limit of requests",
                "error": "rate_limit_exceeded",
                "error_code": 106,
                "message_code": 42,
                "permission": "pages:read"
            }"#,
        );
    });

    let pancake_url = format!("http://{pancake_address}/api/public_api/v2");
    let args = credentials_and_args(&directory, "http://127.0.0.1:1", &pancake_url);
    let output = Command::new(BINARY).args(args).output().unwrap();

    assert!(!output.status.success());
    let stderr = String::from_utf8_lossy(&output.stderr);
    assert!(
        stderr.contains(
            "Pancake to Frappe CRM v16 synchronization failed\nInstance: test\nOperation: scheduled repair"
        ),
        "{stderr}"
    );
    assert!(stderr.contains("Pancake conversation-list page 1"));
    assert!(stderr.contains("since=0"));
    assert!(stderr.contains("after conversation=start"));
    assert!(stderr.contains("message: You have reached the limit of requests"));
    assert!(stderr.contains("error: rate_limit_exceeded"));
    assert!(stderr.contains("error_code: 106"));
    assert!(stderr.contains("message_code: 42"));
    assert!(stderr.contains("permission: pages:read"));
    assert!(!stderr.contains("page-token"));

    pancake_worker.join().unwrap();
    fs::remove_dir_all(directory).unwrap();
}

#[test]
fn repair_alert_preserves_create_and_follow_up_lookup_failures() {
    let directory = temp_dir("pancake-repair-create-fallback-error-test");
    let matrix_socket = directory.join("matrix.sock");
    let (matrix_requests, matrix_worker) = mock_matrix(&matrix_socket);

    let pancake_listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let pancake_address = pancake_listener.local_addr().unwrap();
    let pancake_worker = thread::spawn(move || {
        let (mut stream, _) = pancake_listener.accept().unwrap();
        let _ = read_request(&mut stream);
        respond(
            &mut stream,
            r#"{"success":true,"conversations":[{"id":"conversation-create-failed","customer_id":"customer-create-failed","phone":"555-0100"}]}"#,
        );
    });

    let frappe_listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let frappe_address = frappe_listener.local_addr().unwrap();
    let frappe_worker = thread::spawn(move || {
        for index in 0..3 {
            let (mut stream, _) = frappe_listener.accept().unwrap();
            let request = read_request(&mut stream);
            match index {
                0 => {
                    assert!(request.starts_with("GET /api/resource/CRM%20Lead?filters="));
                    respond(&mut stream, r#"{"data":[]}"#);
                }
                1 => {
                    assert!(request.starts_with("POST /api/resource/CRM%20Lead "));
                    respond_status(
                        &mut stream,
                        417,
                        "Expectation Failed",
                        r#"{"exception":"frappe.exceptions.ValidationError: create rejected"}"#,
                    );
                }
                _ => {
                    assert!(request.starts_with("GET /api/resource/CRM%20Lead?filters="));
                    respond_status(
                        &mut stream,
                        417,
                        "Expectation Failed",
                        r#"{"exception":"frappe.exceptions.PermissionError: fallback lookup rejected"}"#,
                    );
                }
            }
        }
    });

    let pancake_url = format!("http://{pancake_address}/api/public_api/v2");
    let frappe_url = format!("http://{frappe_address}");
    let args = credentials_and_args(&directory, &frappe_url, &pancake_url);
    let output = Command::new(BINARY)
        .args(args)
        .env("NO_PROXY", "localhost,127.0.0.1,::1")
        .env("no_proxy", "localhost,127.0.0.1,::1")
        .output()
        .unwrap();

    assert!(!output.status.success());
    let matrix_request = matrix_requests.recv_timeout(Duration::from_secs(5)).unwrap();
    assert!(matrix_request.contains("Frappe CRM create failed: POST"));
    assert!(matrix_request.contains("create rejected"));
    assert!(matrix_request.contains("follow-up lookup also failed: GET"));
    assert!(matrix_request.contains("fallback lookup rejected"));

    pancake_worker.join().unwrap();
    frappe_worker.join().unwrap();
    matrix_worker.join().unwrap();
    fs::remove_dir_all(directory).unwrap();
}

#[test]
fn repair_alerts_when_pancake_response_has_no_conversations_array() {
    let directory = temp_dir("pancake-repair-invalid-shape-test");
    let matrix_socket = directory.join("matrix.sock");
    let (matrix_requests, matrix_worker) = mock_matrix(&matrix_socket);

    let pancake_listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let pancake_address = pancake_listener.local_addr().unwrap();
    let pancake_worker = thread::spawn(move || {
        let (mut stream, _) = pancake_listener.accept().unwrap();
        let _ = read_request(&mut stream);
        respond(&mut stream, r#"{"success":true,"data":[]}"#);
    });

    let pancake_url = format!("http://{pancake_address}/api/public_api/v2");
    let args = credentials_and_args(&directory, "http://127.0.0.1:1", &pancake_url);
    let output = Command::new(BINARY)
        .args(args)
        .env("NO_PROXY", "localhost,127.0.0.1,::1")
        .env("no_proxy", "localhost,127.0.0.1,::1")
        .output()
        .unwrap();

    assert!(!output.status.success());
    let matrix_request = matrix_requests.recv_timeout(Duration::from_secs(5)).unwrap();
    assert!(matrix_request.contains("Pancake conversation-list page 1"));
    assert!(matrix_request.contains("response did not contain a conversations array"));

    pancake_worker.join().unwrap();
    matrix_worker.join().unwrap();
    fs::remove_dir_all(directory).unwrap();
}


#[test]
fn repair_reports_unique_customer_id_conflict_after_discarding_an_old_lead() {
    let directory = temp_dir("pancake-repair-old-unique-lead-test");
    let pancake_listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let pancake_address = pancake_listener.local_addr().unwrap();
    let pancake_worker = thread::spawn(move || {
        let (mut stream, _) = pancake_listener.accept().unwrap();
        let _ = read_request(&mut stream);
        respond(
            &mut stream,
            r#"{"success":true,"conversations":[{"id":"conversation-old","customer_id":"customer-old","phone":"555-0100"}]}"#,
        );
    });
    let frappe_listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let frappe_address = frappe_listener.local_addr().unwrap();
    let frappe_worker = thread::spawn(move || {
        let old_date = date_days_ago(40);
        for method in ["GET", "POST", "GET"] {
            let (mut stream, _) = frappe_listener.accept().unwrap();
            let request = read_request(&mut stream);
            assert!(request.starts_with(method));
            if method == "POST" {
                respond_status(
                    &mut stream,
                    417,
                    "Expectation Failed",
                    r#"{"exc_type":"UniqueValidationError","message":"custom_pancake_customer_id already exists"}"#,
                );
            } else {
                assert!(request.contains("customer-old"));
                respond(
                    &mut stream,
                    &format!(r#"{{"data":[{{"name":"CRM-LEAD-OLD","custom_pancake_date_received":"{old_date}"}}]}}"#),
                );
            }
        }
    });
    let pancake_url = format!("http://{pancake_address}/api/public_api/v2");
    let frappe_url = format!("http://{frappe_address}");
    let mut args = credentials_and_args(&directory, &frappe_url, &pancake_url);
    args.extend(["--duplicate-older-than".to_owned(), "30d".to_owned()]);
    let output = Command::new(BINARY).args(args).output().unwrap();
    assert!(!output.status.success());
    let stderr = String::from_utf8_lossy(&output.stderr);
    assert!(stderr.contains("UniqueValidationError"), "{stderr}");
    assert!(stderr.contains("duplicate-older-than"), "{stderr}");
    assert!(stderr.contains("non-unique external-ID field"), "{stderr}");
    assert!(!directory.join("state/cursor").exists());

    pancake_worker.join().unwrap();
    frappe_worker.join().unwrap();
    fs::remove_dir_all(directory).unwrap();
}

#[test]
fn repair_reuses_historical_customer_leads_across_imports_without_an_age_filter() {
    let directory = temp_dir("pancake-repair-no-age-filter-test");
    let pancake_listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let pancake_address = pancake_listener.local_addr().unwrap();
    let pancake_worker = thread::spawn(move || {
        for _ in 0..2 {
            let (mut stream, _) = pancake_listener.accept().unwrap();
            let _ = read_request(&mut stream);
            respond(
                &mut stream,
                r#"{"success":true,"conversations":[
                    {"id":"conversation-1","customer_id":"customer-old","inserted_at":"2000-01-01T00:00:00","phone":"555-0100"},
                    {"id":"conversation-2","customer_id":"customer-old","inserted_at":"2000-01-02T00:00:00","phone":"555-0200"}
                ]}"#,
            );
        }
    });
    let frappe_listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let frappe_address = frappe_listener.local_addr().unwrap();
    let frappe_worker = thread::spawn(move || {
        for (index, method) in ["GET", "POST", "GET", "PUT", "GET", "PUT", "GET", "PUT"]
            .iter()
            .enumerate()
        {
            let (mut stream, _) = frappe_listener.accept().unwrap();
            let request = read_request(&mut stream);
            assert!(request.starts_with(&format!("{method} /api/resource/CRM%20Lead")));
            let response = if index == 0 {
                r#"{"data":[]}"#
            } else if *method == "GET" {
                assert!(request.contains("customer-old"));
                r#"{"data":[{"name":"CRM-LEAD-OLD","custom_pancake_date_received":"2000-01-01"}]}"#
            } else {
                assert!(request.contains("\"custom_pancake_customer_id\":\"customer-old\""));
                if *method == "PUT" {
                    assert!(request.starts_with("PUT /api/resource/CRM%20Lead/CRM-LEAD-OLD "));
                    assert!(!request.contains("\"custom_pancake_date_received\":"));
                } else {
                    assert!(request.contains("\"custom_pancake_date_received\":\"2000-01-01\""));
                }
                r#"{"data":{"name":"CRM-LEAD-OLD"}}"#
            };
            respond(&mut stream, response);
        }
    });
    let pancake_url = format!("http://{pancake_address}/api/public_api/v2");
    let frappe_url = format!("http://{frappe_address}");
    let args = credentials_and_args(&directory, &frappe_url, &pancake_url);
    assert!(!args.iter().any(|arg| arg == "--duplicate-older-than"));
    for _ in 0..2 {
        let output = Command::new(BINARY).args(&args).output().unwrap();
        assert!(output.status.success(), "{}", String::from_utf8_lossy(&output.stderr));
        assert!(directory.join("state/cursor").exists());
    }

    pancake_worker.join().unwrap();
    frappe_worker.join().unwrap();
    fs::remove_dir_all(directory).unwrap();
}
