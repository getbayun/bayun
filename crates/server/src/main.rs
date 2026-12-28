// SPDX-License-Identifier: AGPL-3.0-only

//! The Bayun server. Its settings come from environment variables (ADR-0072).

mod admin;
mod backups;
mod settings;
mod web;

use std::{
    env,
    error::Error,
    io::{self, Write},
    net::SocketAddr,
    path::PathBuf,
    process::ExitCode,
};

use bayun_scanner::{Scanner, Scans};
use bayun_storage::{Database, outdated_version};
use tokio::net::TcpListener;
use tracing::info;

use crate::{
    admin::{Action, AdminError},
    backups::{BackupError, Backups, Reason},
    settings::{Settings, SettingsError},
};

/// Why the server couldn't start or work.
#[derive(Debug, thiserror::Error)]
enum ServerError {
    #[error(
        "unknown arguments, use `bayun` to start the server, \
         `bayun admin create <login>`, `bayun admin reset-password <login>`, \
         `bayun admin pair <login> <address of the server> [<profile>]`, \
         `bayun backup create`, `bayun backup list` or `bayun backup restore <name>`"
    )]
    Arguments,
    #[error(transparent)]
    Admin(#[from] AdminError),
    #[error(transparent)]
    Backup(#[from] BackupError),
    #[error("the database needs an update, but it can't be copied before that")]
    BeforeUpdate(#[source] BackupError),
    #[error(transparent)]
    Settings(#[from] SettingsError),
    #[error("the data folder {} doesn't exist", .0.display())]
    NoDataFolder(PathBuf),
    #[error("the web app isn't in {}", .0.display())]
    NoWebApp(PathBuf),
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
    // Nobody is left to tell when this fails too.
    let _ = writeln!(io::stderr(), "bayun: {}", with_causes(&error));
    ExitCode::FAILURE
}

/// The text of an error and of everything that led to it.
fn with_causes(error: &dyn Error) -> String {
    let mut message = error.to_string();
    let mut source = error.source();
    while let Some(cause) = source {
        message = format!("{message}: {cause}");
        source = cause.source();
    }
    message
}

/// What to do, from the arguments.
enum Command<'a> {
    Serve,
    Admin(Action<'a>, &'a str),
    CreateBackup,
    ListBackups,
    RestoreBackup(&'a str),
}

async fn run() -> Result<(), ServerError> {
    let arguments: Vec<_> = env::args_os().skip(1).collect();
    let arguments: Vec<_> = arguments.iter().map(|argument| argument.to_str()).collect();
    let command = match arguments[..] {
        [] => Command::Serve,
        [Some("admin"), Some("create"), Some(login)] => Command::Admin(Action::Create, login),
        [Some("admin"), Some("reset-password"), Some(login)] => {
            Command::Admin(Action::ResetPassword, login)
        }
        [Some("admin"), Some("pair"), Some(login), Some(address)] => {
            Command::Admin(Action::Pair(address, None), login)
        }
        [
            Some("admin"),
            Some("pair"),
            Some(login),
            Some(address),
            Some(profile),
        ] => Command::Admin(Action::Pair(address, Some(profile)), login),
        [Some("backup"), Some("create")] => Command::CreateBackup,
        [Some("backup"), Some("list")] => Command::ListBackups,
        [Some("backup"), Some("restore"), Some(name)] => Command::RestoreBackup(name),
        _ => return Err(ServerError::Arguments),
    };
    let settings = Settings::read(env::vars_os())?;
    // Creating it would hide a typo or a disk that isn't connected.
    if !settings.data_dir.is_dir() {
        return Err(ServerError::NoDataFolder(settings.data_dir));
    }
    let backups = Backups::new(&settings.data_dir, &settings.backup_dir);
    let mut output = io::stdout();
    // The work is done, so a closed output isn't a failure.
    let _ = match command {
        Command::Serve => return serve(settings, backups).await,
        Command::Admin(action, login) => {
            let _lock = backups.lock_for_use()?;
            let database = open_database(&backups).await?;
            let result = admin::run(&database, action, login).await;
            database.close().await;
            return Ok(result?);
        }
        Command::CreateBackup => {
            let _lock = backups.lock_for_use()?;
            let backup = backups.create(Reason::Manual).await?;
            writeln!(output, "Made the backup {}", backup.name)
        }
        Command::ListBackups => {
            let lines = backups.list()?.into_iter().map(|(backup, size)| {
                let megabytes = size.div_ceil(1_000_000);
                format!("{}  {megabytes} MB\n", backup.name)
            });
            write!(output, "{}", lines.collect::<String>())
        }
        Command::RestoreBackup(name) => {
            let replaced = backups.restore(name).await?;
            let note = replaced.map(|name| format!(". The replaced database is now {name}"));
            writeln!(output, "Restored {name}{}", note.unwrap_or_default())
        }
    };
    Ok(())
}

async fn serve(settings: Settings, backups: Backups) -> Result<(), ServerError> {
    tracing_subscriber::fmt()
        .with_max_level(settings.log)
        .init();
    let stop = stop_signal().map_err(ServerError::Signal)?;
    if let Some(folder) = &settings.web_dir
        && !folder.join(web::START_PAGE).is_file()
    {
        return Err(ServerError::NoWebApp(folder.clone()));
    }

    // Before the database, so that a second server started by mistake doesn't touch it.
    let listen_error = |error| ServerError::Listen(settings.listen, error);
    let listener = TcpListener::bind(settings.listen)
        .await
        .map_err(listen_error)?;
    let address = listener.local_addr().map_err(listen_error)?;
    let _lock = backups.lock_for_use()?;
    let database = open_database(&backups).await?;

    info!("listening on http://{address}");
    let scans = Scans::new(Scanner::new(database.clone()).with_cache_dir(&settings.cache_dir));
    scans.start().await.map_err(ServerError::Libraries)?;
    let router = bayun_api::router(database.clone(), scans.clone(), &settings.trusted_proxies);
    let router = match &settings.web_dir {
        Some(folder) => web::with_web_app(router, folder),
        None => router,
    };
    let daily = tokio::spawn(backups.keep_making(database.clone()));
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
    // An unfinished copy never gets its final name.
    daily.abort();
    let _ = daily.await;
    database.close().await;
    served.map_err(ServerError::Serve)?;
    info!("stopped");
    Ok(())
}

/// Opens the database. When this version has to change its tables, it is copied first.
async fn open_database(backups: &Backups) -> Result<Database, ServerError> {
    let path = backups.database();
    let in_database = |error| ServerError::Database(path.clone(), error);
    let version = outdated_version(&path).await.map_err(in_database)?;
    if version.is_none() {
        return Database::open(&path).await.map_err(in_database);
    }
    let backup = backups.create(Reason::Update).await;
    let backup = backup.map_err(ServerError::BeforeUpdate)?;
    info!(
        name = backup.name,
        "made a backup before an update of the database"
    );
    // The older copies stay until the update works, because a server that starts again and
    // again would push them out with copies of a half updated database.
    let opened = Database::open(&path).await.map_err(in_database);
    if opened.is_ok() {
        backups.delete_old(Reason::Update);
    } else if outdated_version(&path).await.ok() == Some(version) {
        // Nothing changed, so the next start makes the same copy.
        backups.delete(&backup);
    }
    opened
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
