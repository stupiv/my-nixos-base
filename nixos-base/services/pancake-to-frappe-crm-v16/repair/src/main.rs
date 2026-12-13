use pancake_to_frappe_crm_v16::{load_settings, read_credentials, repair, MatrixNotifier};
use reqwest::Client;
use std::env;
use std::time::Duration;

#[tokio::main]
async fn main() {
    if let Err(error) = run().await {
        eprintln!("{error}");
        std::process::exit(1);
    }
}

async fn run() -> Result<(), String> {
    let args: Vec<String> = env::args().skip(1).collect();
    let settings = load_settings(&args)?;
    let credentials = read_credentials(&settings)?;
    let client = Client::builder()
        .timeout(Duration::from_secs(60))
        .build()
        .map_err(|_| "could not initialize the HTTP client".to_owned())?;
    let notifier = MatrixNotifier::new(
        settings.matrix_socket_path(),
        settings.matrix_totp_secret(),
        settings.instance().to_owned(),
    )?;
    match repair(&settings, &credentials, &client).await {
        Ok(()) => Ok(()),
        Err(error) => {
            notifier.report("scheduled repair", &error).await;
            Err(error)
        }
    }
}
