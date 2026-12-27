// SPDX-License-Identifier: AGPL-3.0-only

//! The Bayun server. Its settings come from environment variables (ADR-0072).

mod admin;
mod settings;

use std::{
    env,
    error::Error,
    io::{self, Write},
    net::SocketAddr,
    path::PathBuf,
    process::ExitCode,
};

use bayun_scanner::{Scanner, Scans};
use bayun_storage::Database;
use tokio::net::TcpListener;
use tracing::info;

use crate::{
    admin::{Action, AdminError},
    settings::{Settings, SettingsError},
};

/// Why the server couldn't start or work.
#[derive(Debug, thiserror::Error)]
enum ServerError {
    #[error(
        "unknown arguments, use `bayun` to start the server, \
         `bayun admin create <login>` or `bayun admin reset-password <login>`"
    )]
    Arguments,
    #[error(transparent)]
    Admin(#[from] AdminError),
    #[error(transparent)]
    Settings(#[from] SettingsError),
    #[error("the data folder {} doesn't exist", .0.display())]
    NoDataFolder(PathBuf),
    #[error("can't listen on {0}")]
    Listen(SocketAddr, #[source] io::Error),
    #[error("can't open the database {}", .0.display())]
    Database(PathBuf, #[source] bayun_storage::Error),
    #[error("can't read the libraries")]
    Libraries(#[source] bayun_storage::Error),
    #[error("can't wait for the signal to stop")]
    Signal(#[source] io::Error),
    #[error("the server stopped working")]
    Serve(#[source] io::Error),
}

#[tokio::main]
async fn main() -> ExitCode {
    let Err(error) = run().await else {
        return ExitCode::SUCCESS;
    };
    let mut message = error.to_string();
    let mut source = error.source();
    while let Some(cause) = source {
        message = format!("{message}: {cause}");
        source = cause.source();
    }
    // Nobody is left to tell when this fails too.
    let _ = writeln!(io::stderr(), "bayun: {message}");
    ExitCode::FAILURE
}

async fn run() -> Result<(), ServerError> {
    let arguments: Vec<_> = env::args_os().skip(1).collect();
    let arguments: Vec<_> = arguments.iter().map(|argument| argument.to_str()).collect();
    let admin = match arguments[..] {
        [] => None,
        [Some("admin"), Some("create"), Some(login)] => Some((Action::Create, login)),
        [Some("admin"), Some("reset-password"), Some(login)] => {
            Some((Action::ResetPassword, login))
        }
        _ => return Err(ServerError::Arguments),
    };
    let settings = Settings::read(env::vars_os())?;
    // Creating it would hide a typo or a disk that isn't connected.
    if !settings.data_dir.is_dir() {
        return Err(ServerError::NoDataFolder(settings.data_dir));
    }
    let Some((action, login)) = admin else {
        return serve(settings).await;
    };
    let database = open_database(&settings).await?;
    let result = admin::run(&database, action, login).await;
    database.close().await;
    Ok(result?)
}

async fn serve(settings: Settings) -> Result<(), ServerError> {
    tracing_subscriber::fmt()
        .with_max_level(settings.log)
        .init();
    let stop = stop_signal().map_err(ServerError::Signal)?;

    // Before the database, so that a second server started by mistake doesn't touch it.
    let listen_error = |error| ServerError::Listen(settings.listen, error);
    let listener = TcpListener::bind(settings.listen)
        .await
        .map_err(listen_error)?;
    let address = listener.local_addr().map_err(listen_error)?;
    let database = open_database(&settings).await?;

    info!("listening on http://{address}");
    let scans = Scans::new(Scanner::new(database.clone()).with_cache_dir(&settings.cache_dir));
    scans.start().await.map_err(ServerError::Libraries)?;
    let router = bayun_api::router(database.clone(), scans.clone(), &settings.trusted_proxies);
    // A scan stops after the file it is reading.
    let stop = async move {
        stop.await;
        scans.stop().await;
    };
    let service = router.into_make_service_with_connect_info::<SocketAddr>();
    // shortcut: waits for a slow client as long as it takes, add a limit when the
    // server sends whole files
    let served = axum::serve(listener, service)
        .with_graceful_shutdown(stop)
        .await;
    database.close().await;
    served.map_err(ServerError::Serve)?;
    info!("stopped");
    Ok(())
}

async fn open_database(settings: &Settings) -> Result<Database, ServerError> {
    let path = settings.data_dir.join("bayun.db");
    Database::open(&path)
        .await
        .map_err(|error| ServerError::Database(path, error))
}

/// Ends when someone presses Ctrl+C or the system asks the server to stop, for
/// example with `docker stop`.
#[cfg(unix)]
fn stop_signal() -> io::Result<impl Future<Output = ()>> {
    use tokio::signal::unix::{SignalKind, signal};

    let mut interrupt = signal(SignalKind::interrupt())?;
    let mut terminate = signal(SignalKind::terminate())?;
    Ok(async move {
        tokio::select! {
            _ = interrupt.recv() => {}
            _ = terminate.recv() => {}
        }
    })
}

/// Ends when someone presses Ctrl+C.
#[cfg(windows)]
fn stop_signal() -> io::Result<impl Future<Output = ()>> {
    let mut interrupt = tokio::signal::windows::ctrl_c()?;
    Ok(async move {
        interrupt.recv().await;
    })
}
