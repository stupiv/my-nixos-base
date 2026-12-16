use std::fs;
use std::time::Duration;

const BINARY: &str = env!("CARGO_BIN_EXE_webhook");

mod common;

use common::{
    credentials_and_args, date_days_ago, mock_duplicate_frappe, mock_failing_frappe, mock_frappe,
    mock_frappe_duplicate_cutoff, mock_frappe_retrying_lookup, mock_frappe_reuses_customer,
    mock_matrix, start_service, temp_dir, wait_for_socket, webhook_request,
    webhook_request_with_ips,
};

#[test]
fn webhook_uses_cloudflare_ip_header_and_rejects_spoofed_forwarded_for() {
    let directory = temp_dir("pancake-webhook-test");
    let (frappe_url, frappe_requests, frappe_worker) = mock_frappe();
    let mut args = credentials_and_args(
        &directory,
        &frappe_url,
        "https://pancake.invalid/api/public_api/v2",
    );
    let lead_source = args.iter().position(|arg| arg == "--lead-source").unwrap() + 1;
    args[lead_source] = "Pancake Custom".to_owned();
    let socket_path = directory.join("webhook.sock");
    let mut child = start_service(BINARY, &args);
    wait_for_socket(&socket_path, &mut child);

    let body = r#"{
        "event_type":"messaging",
        "data":{
            "conversation":{"id":"conversation-1","customer_id":"customer-1","phone":"555-0100","from":{"name":"Ada Lovelace"}},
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
    assert!(create.contains("\"source\":\"Pancake Custom\""));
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
    let mut child = start_service(BINARY, &args);
    wait_for_socket(&socket_path, &mut child);

    let body = r#"{"data":{"conversation":{"id":"conversation-retry","customer_id":"customer-retry","phone":"555-0100"}}}"#;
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
    let mut child = start_service(BINARY, &args);
    wait_for_socket(&socket_path, &mut child);

    let no_phone = r#"{"data":{"conversation":{"id":"conversation-no-phone","customer_id":"customer-1"}}}"#;
    assert!(webhook_request(&socket_path, "203.171.22.6", no_phone).starts_with("HTTP/1.1 200 OK"));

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
    assert!(!update.contains("\"status\""));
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
    args.extend(["--duplicate-older-than".to_owned(), "30d".to_owned()]);
    let socket_path = directory.join("webhook.sock");
    let mut child = start_service(BINARY, &args);
    wait_for_socket(&socket_path, &mut child);

    let old_date = date_days_ago(40);
    let recent_date = date_days_ago(5);
    let older = format!(
        r#"{{"data":{{"conversation":{{"id":"conversation-old","customer_id":"customer-old","phone":"555-0100","page_customer":{{"name":"Ada Lovelace"}}}},"message":{{"inserted_at":"{old_date}T09:00:00"}}}}}}"#
    );
    let recent = format!(
        r#"{{"data":{{"conversation":{{"id":"conversation-recent","customer_id":"customer-recent","phone":"555-0100","page_customer":{{"name":"Grace Hopper"}}}},"message":{{"inserted_at":"{recent_date}T09:00:00"}}}}}}"#
    );
    assert!(webhook_request(&socket_path, "203.171.22.6", &older)
        .starts_with("HTTP/1.1 200 OK"));
    assert!(webhook_request(&socket_path, "203.171.22.6", &recent)
        .starts_with("HTTP/1.1 200 OK"));

    let older_lookup = frappe_requests.recv_timeout(Duration::from_secs(5)).unwrap();
    let create = frappe_requests.recv_timeout(Duration::from_secs(5)).unwrap();
    let recent_lookup = frappe_requests.recv_timeout(Duration::from_secs(5)).unwrap();
    let update = frappe_requests.recv_timeout(Duration::from_secs(5)).unwrap();

    assert!(older_lookup.starts_with("GET /api/resource/CRM%20Lead?filters="));
    assert!(create.starts_with("POST /api/resource/CRM%20Lead "));
    assert!(create.contains("\"custom_pancake_customer_id\":\"customer-old\""));
    assert!(create.contains(&format!("\"custom_pancake_date_received\":\"{old_date}\"")));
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
    let mut child = start_service(BINARY, &args);
    wait_for_socket(&socket_path, &mut child);

    let body = r#"{"data":{"conversation":{"id":"conversation-duplicate","customer_id":"customer-duplicate","phone":"555-0100"}}}"#;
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
    let mut child = start_service(BINARY, &args);
    wait_for_socket(&socket_path, &mut child);

    let body = r#"{"data":{"conversation":{"id":"conversation-error","customer_id":"customer-error","phone":"555-0100"}}}"#;
    assert!(webhook_request(&socket_path, "203.171.22.6", body).starts_with("HTTP/1.1 200 OK"));
    let frappe_request = frappe_requests.recv_timeout(Duration::from_secs(5)).unwrap();
    assert!(frappe_request.starts_with("GET /api/resource/CRM%20Lead?filters="));

    let matrix_request = matrix_requests.recv_timeout(Duration::from_secs(5)).unwrap();
    assert!(matrix_request.starts_with("POST /send HTTP/1.1"));
    assert!(matrix_request.to_ascii_lowercase().contains("x-totp-code:"));
    assert!(matrix_request.contains("Pancake to Frappe CRM v16 synchronization failed"));
    assert!(matrix_request.contains("Instance: test"));
    assert!(matrix_request.contains("Operation: webhook processing"));
    assert!(matrix_request.contains("retry 1/12; another retry scheduled"));
    assert!(matrix_request.contains("conversation_id=conversation-error"));
    assert!(matrix_request.contains("customer_id=customer-error"));
    assert!(matrix_request.contains("GET http://127.0.0.1:"));
    assert!(matrix_request.contains("/api/resource/CRM%20Lead"));
    assert!(matrix_request.contains("failed with HTTP 500"));
    assert!(matrix_request.contains("frappe.exceptions.ValidationError"));
    assert!(matrix_request.contains("Email address is already registered"));
    assert!(!matrix_request.contains("frappe-key"));
    assert!(!matrix_request.contains("frappe-secret"));
    assert!(!matrix_request.contains("page-token"));
    assert!(!matrix_request.contains("page_access_token"));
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

