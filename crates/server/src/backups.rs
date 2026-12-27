// SPDX-License-Identifier: AGPL-3.0-only

//! Making, keeping and restoring copies of the database (ADR-0043).

use std::{
    ffi::OsString,
    fs::{self, File, OpenOptions, TryLockError},
    io,
    path::{Path, PathBuf},
    time::Duration,
};

use bayun_storage::{BackupOutcome, Database, UnixMillis, check_copy, copy_database};
use jiff::{SignedDuration, Timestamp, civil::DateTime, tz::TimeZone};
use tokio::{
    task::{JoinError, spawn_blocking},
    time::sleep,
};
use tracing::{error, info, warn};

use crate::with_causes;

const DAY: SignedDuration = SignedDuration::from_hours(24);
const HOUR: Duration = Duration::from_hours(1);
const TIME: &str = "%Y-%m-%dT%H%M%SZ";

/// Why a copy was made. It decides how long the copy stays.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum Reason {
    Daily,
    /// A new version is going to change the tables.
    Update,
    /// Someone asked for it.
    Manual,
}

impl Reason {
    const ALL: [Self; 3] = [Self::Daily, Self::Update, Self::Manual];

    fn name(self) -> &'static str {
        match self {
            Self::Daily => "daily",
            Self::Update => "before-update",
            Self::Manual => "manual",
        }
    }

    /// How many of these copies stay.
    fn kept(self) -> usize {
        match self {
            Self::Daily => 7,
            Self::Update => 3,
            Self::Manual => usize::MAX,
        }
    }
}

/// Why a copy couldn't be made or restored.
#[derive(Debug, thiserror::Error)]
pub(crate) enum BackupError {
    #[error("the folder for backups {} doesn't exist", .0.display())]
    NoFolder(PathBuf),
    #[error("there is no database {} to copy", .0.display())]
    NoDatabase(PathBuf),
    #[error("can't use {}", .0.display())]
    File(PathBuf, #[source] io::Error),
    #[error("can't make a good copy of the database")]
    Copy(#[source] bayun_storage::Error),
    #[error("there is no backup {0}, `bayun backup list` shows all of them")]
    Unknown(String),
    #[error("the backup {0} can't be restored")]
    Unusable(String, #[source] bayun_storage::Error),
    #[error("the server uses the database, stop it first")]
    InUse,
    #[error("a backup is being restored, try again later")]
    Restoring,
    #[error("a task for backups stopped")]
    Task(#[from] JoinError),
}

impl BackupError {
    /// The name for clients, as in the list of jobs.
    fn name(&self) -> &'static str {
        match self {
            Self::NoFolder(_) => "folder_unavailable",
            Self::File(_, error) if error.kind() == io::ErrorKind::StorageFull => "disk_full",
            Self::Copy(error) if error.is_disk_full() => "disk_full",
            _ => "internal",
        }
    }
}

/// A finished copy.
#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) struct Backup {
    pub(crate) name: String,
    made_at: Timestamp,
    reason: Reason,
}

impl Backup {
    fn new(made_at: Timestamp, reason: Reason) -> Self {
        let name = format!("bayun-{}-{}.db", made_at.strftime(TIME), reason.name());
        Self {
            name,
            made_at,
            reason,
        }
    }

    /// Reads a name and accepts only one that [`Backup::new`] gives, because other files
    /// in the folder aren't ours to delete or restore.
    fn parse(name: &str) -> Option<Self> {
        let (time, reason) = name.strip_prefix("bayun-")?.split_at_checked(18)?;
        let reason = reason.strip_prefix('-')?.strip_suffix(".db")?;
        let reason = Reason::ALL.into_iter().find(|kind| kind.name() == reason)?;
        let time = DateTime::strptime(TIME, time).ok()?;
        let backup = Self::new(TimeZone::UTC.to_timestamp(time).ok()?, reason);
        (backup.name == name).then_some(backup)
    }
}

/// The database and the folder with its copies.
#[derive(Debug, Clone)]
pub(crate) struct Backups {
    data_dir: PathBuf,
    folder: PathBuf,
}

impl Backups {
    pub(crate) fn new(data_dir: &Path, folder: &Path) -> Self {
        Self {
            data_dir: data_dir.into(),
            folder: folder.into(),
        }
    }

    pub(crate) fn database(&self) -> PathBuf {
        self.data_dir.join("bayun.db")
    }

    /// Says that a program uses the database, until the file is dropped.
    pub(crate) fn lock_for_use(&self) -> Result<File, BackupError> {
        self.lock(File::try_lock_shared, BackupError::Restoring)
    }

    fn lock(
        &self,
        lock: impl Fn(&File) -> Result<(), TryLockError>,
        when_taken: BackupError,
    ) -> Result<File, BackupError> {
        let path = self.data_dir.join("bayun.lock");
        let mut options = OpenOptions::new();
        // Windows locks only a file that is open for reading or writing.
        options.read(true).write(true).create(true).truncate(false);
        let file = options.open(&path).map_err(in_file(&path))?;
        match lock(&file) {
            Ok(()) => Ok(file),
            Err(TryLockError::WouldBlock) => Err(when_taken),
            Err(TryLockError::Error(error)) => Err(BackupError::File(path, error)),
        }
    }

    /// Every copy with its size, the latest first.
    pub(crate) fn list(&self) -> Result<Vec<(Backup, u64)>, BackupError> {
        self.check_folder()?;
        let mut backups = Vec::new();
        for file in fs::read_dir(&self.folder).map_err(in_file(&self.folder))? {
            let file = file.map_err(in_file(&self.folder))?;
            if let Some(backup) = file.file_name().to_str().and_then(Backup::parse) {
                let size = file.metadata().map_err(in_file(&file.path()))?.len();
                backups.push((backup, size));
            }
        }
        backups.sort_by_key(|(backup, _)| (std::cmp::Reverse(backup.made_at), backup.name.clone()));
        Ok(backups)
    }

    /// Creates only the default folder. Another one that is missing can mean a disk that
    /// isn't connected.
    fn check_folder(&self) -> Result<(), BackupError> {
        if self.folder == self.data_dir.join("backups") {
            fs::create_dir_all(&self.folder).map_err(in_file(&self.folder))?;
        }
        if self.folder.is_dir() {
            Ok(())
        } else {
            Err(BackupError::NoFolder(self.folder.clone()))
        }
    }

    /// Makes a copy and checks it.
    pub(crate) async fn create(&self, reason: Reason) -> Result<Backup, BackupError> {
        let database = self.database();
        if !database.is_file() {
            return Err(BackupError::NoDatabase(database));
        }
        self.check_folder()?;
        let mut backup = Backup::new(Timestamp::now(), reason);
        // Two copies in one second get different names.
        while self.folder.join(&backup.name).exists() {
            backup = Backup::new(backup.made_at + SignedDuration::from_secs(1), reason);
        }
        let path = self.folder.join(&backup.name);
        let unfinished = Unfinished::new(&path)?;
        copy_database(&database, &unfinished.0)
            .await
            .map_err(BackupError::Copy)?;
        check_copy(&unfinished.0).await.map_err(BackupError::Copy)?;
        spawn_blocking(move || unfinished.finish(&path)).await??;
        Ok(backup)
    }

    pub(crate) fn delete(&self, backup: &Backup) {
        if let Err(error) = fs::remove_file(self.folder.join(&backup.name)) {
            warn!(%error, name = backup.name, "can't delete a backup");
        }
    }

    /// Deletes the oldest copies made for this reason. Only for use after a good one.
    pub(crate) fn delete_old(&self, reason: Reason) {
        let backups = match self.list() {
            Ok(backups) => backups,
            Err(error) => return warn!(%error, "can't look for old backups"),
        };
        let same = backups.iter().filter(|(backup, _)| backup.reason == reason);
        for (backup, _) in same.skip(reason.kept()) {
            self.delete(backup);
        }
        // Left by a program that was killed. A newer one can still be in use.
        for file in fs::read_dir(&self.folder).into_iter().flatten().flatten() {
            let name = file.file_name();
            let name = name.to_str().and_then(|name| name.strip_suffix(".new"));
            let unfinished = name.and_then(Backup::parse);
            if unfinished.is_some_and(|new| Timestamp::now().duration_since(new.made_at) > DAY) {
                let _ = fs::remove_file(file.path());
            }
        }
    }

    /// Replaces the database with a copy, and returns the name under which the replaced
    /// one stays.
    pub(crate) async fn restore(&self, name: &str) -> Result<Option<String>, BackupError> {
        let _lock = self.lock(File::try_lock, BackupError::InUse)?;
        self.check_folder()?;
        let from = self.folder.join(name);
        if Backup::parse(name).is_none() || !from.is_file() {
            return Err(BackupError::Unknown(name.into()));
        }

        // The check is of the file that will be used, and the backup itself isn't opened.
        let database = self.database();
        let unfinished = Unfinished::new(&database)?;
        let to = unfinished.0.clone();
        spawn_blocking(move || fs::copy(&from, &to).map_err(in_file(&from))).await??;
        check_copy(&unfinished.0)
            .await
            .map_err(|error| BackupError::Unusable(name.into(), error))?;
        let replaced = self.keep_replaced(&database)?;
        spawn_blocking(move || unfinished.finish(&database)).await??;
        Ok(replaced)
    }

    /// Keeps the present database under another name, also when it is damaged.
    fn keep_replaced(&self, database: &Path) -> Result<Option<String>, BackupError> {
        let name = format!("bayun-replaced-{}.db", Timestamp::now().strftime(TIME));
        let replaced = self.data_dir.join(&name);
        let is_there = database.exists();
        if is_there {
            // Both names lead to it until the new one takes its place, so there is always a
            // database. Not every disk can do that.
            fs::hard_link(database, &replaced)
                .or_else(|error| match error.kind() {
                    io::ErrorKind::AlreadyExists => Err(error),
                    _ => fs::copy(database, &replaced).map(|_| ()),
                })
                .map_err(in_file(&replaced))?;
        }
        // The newest changes after a crash. Next to the restored database they would damage it.
        let changes = with_suffix(database, "-wal");
        if changes.exists() {
            fs::rename(&changes, with_suffix(&replaced, "-wal")).map_err(in_file(&changes))?;
        }
        let index = with_suffix(database, "-shm");
        if index.exists() {
            fs::remove_file(&index).map_err(in_file(&index))?;
        }
        Ok(is_there.then_some(name))
    }

    /// Makes a copy every day until it is dropped. It looks every hour, so it tries again
    /// after a failure and notices when the computer was asleep.
    pub(crate) async fn keep_making(self, database: Database) {
        loop {
            let wait = match self.until_next() {
                Ok(wait) if !wait.is_zero() => wait,
                _ => {
                    self.create_daily(&database).await;
                    HOUR
                }
            };
            sleep(wait.min(HOUR)).await;
        }
    }

    /// How long the newest daily copy is good for.
    fn until_next(&self) -> Result<Duration, BackupError> {
        let backups = self.list()?;
        let daily = backups
            .iter()
            .filter(|(backup, _)| backup.reason == Reason::Daily);
        let mut ages = daily.map(|(backup, _)| Timestamp::now().duration_since(backup.made_at));
        // One from the future was made with a wrong clock.
        let age = ages.find(|age| !age.is_negative()).unwrap_or(DAY);
        Ok((DAY - age).try_into().unwrap_or(Duration::ZERO))
    }

    async fn create_daily(&self, database: &Database) {
        let started_at = now();
        let error = match self.create(Reason::Daily).await {
            Ok(backup) => {
                info!(name = backup.name, "made a backup");
                self.delete_old(Reason::Daily);
                None
            }
            Err(error) => {
                error!(error = with_causes(&error), "can't make the daily backup");
                Some(error.name().to_owned())
            }
        };
        let job = BackupOutcome {
            started_at,
            ended_at: now(),
            error,
        };
        if let Err(error) = database.add_backup_job(&job).await {
            error!(%error, "can't save the job of a backup");
        }
    }
}

/// A file under a temporary name. It is deleted unless it is finished.
struct Unfinished(PathBuf);

impl Unfinished {
    /// Creates an empty file that later gets the name `path`.
    fn new(path: &Path) -> Result<Self, BackupError> {
        let path = with_suffix(path, ".new");
        // From a restore that was killed. The name is only ours.
        let _ = fs::remove_file(&path);
        let mut options = OpenOptions::new();
        options.write(true).create_new(true);
        #[cfg(unix)]
        std::os::unix::fs::OpenOptionsExt::mode(&mut options, 0o600);
        options.open(&path).map_err(in_file(&path))?;
        Ok(Self(path))
    }

    /// Forces the file to the disk and gives it its name.
    fn finish(self, path: &Path) -> Result<(), BackupError> {
        let save = || {
            OpenOptions::new().write(true).open(&self.0)?.sync_all()?;
            fs::rename(&self.0, path)?;
            // The new name also has to reach the disk. Windows can't do it for a folder.
            #[cfg(unix)]
            if let Some(folder) = path.parent() {
                File::open(folder)?.sync_all()?;
            }
            Ok(())
        };
        save().map_err(in_file(path))
    }
}

impl Drop for Unfinished {
    fn drop(&mut self) {
        // It isn't there any more after it is finished.
        let _ = fs::remove_file(&self.0);
    }
}

fn with_suffix(path: &Path, suffix: &str) -> PathBuf {
    let mut path = OsString::from(path);
    path.push(suffix);
    path.into()
}

fn in_file(path: &Path) -> impl Fn(io::Error) -> BackupError {
    move |error| BackupError::File(path.into(), error)
}

fn now() -> UnixMillis {
    UnixMillis(Timestamp::now().as_millisecond())
}

#[cfg(test)]
mod tests {
    use bayun_storage::outdated_version;
    use sqlx::{Connection, SqliteConnection, migrate::Migrator, sqlite::SqliteConnectOptions};

    use super::*;

    fn moment(text: &str) -> Timestamp {
        text.parse().unwrap()
    }

    #[test]
    fn only_our_names_are_backups() {
        let made_at = moment("2026-12-27T02:15:00Z");
        for (reason, name) in [
            (Reason::Daily, "bayun-2026-12-27T021500Z-daily.db"),
            (Reason::Update, "bayun-2026-12-27T021500Z-before-update.db"),
            (Reason::Manual, "bayun-2026-12-27T021500Z-manual.db"),
        ] {
            let backup = Backup::new(made_at, reason);
            assert_eq!(backup.name, name);
            assert_eq!(Backup::parse(name), Some(backup));
        }
        for name in [
            "bayun.db",
            "bayun-daily.db",
            "bayun-2026-12-27T021500Z.db",
            "bayun-2026-12-27T021500Z-mine.db",
            "bayun-2026-12-27T021500Z-daily.db.new",
            "bayun-2026-13-27T021500Z-daily.db",
            "bayun-2026-12-27T021500Z-daily/../x.db",
            "../bayun-2026-12-27T021500Z-daily.db",
            "bayun-2026-12-27T02150żZ-daily.db",
        ] {
            assert_eq!(Backup::parse(name), None, "{name}");
        }
    }

    #[test]
    fn the_newest_ones_of_each_kind_stay() {
        let folder = tempfile::tempdir().unwrap();
        let backups = Backups::new(folder.path(), &folder.path().join("backups"));
        assert_eq!(backups.list().unwrap(), [], "the default folder is created");
        let put = |name: &str| fs::write(backups.folder.join(name), "").unwrap();
        for day in 1..=9 {
            for kind in ["daily", "before-update", "manual"] {
                put(&format!("bayun-2026-11-0{day}T021500Z-{kind}.db"));
            }
        }
        put("bayun-2026-11-01T021500Z-daily.db.new");
        put("holiday.db");
        for reason in Reason::ALL {
            backups.delete_old(reason);
        }

        let left = backups.list().unwrap();
        for (reason, count, oldest) in [
            (Reason::Daily, 7, "2026-11-03T02:15:00Z"),
            (Reason::Update, 3, "2026-11-07T02:15:00Z"),
            (Reason::Manual, 9, "2026-11-01T02:15:00Z"),
        ] {
            let same = left.iter().filter(|(backup, _)| backup.reason == reason);
            let same: Vec<_> = same.map(|(backup, _)| backup.made_at).collect();
            assert_eq!((same.len(), same[count - 1]), (count, moment(oldest)));
        }
        assert!(backups.folder.join("holiday.db").exists());
        assert_eq!(fs::read_dir(&backups.folder).unwrap().count(), 20);
    }

    #[test]
    fn only_daily_copies_move_the_next_one() {
        let folder = tempfile::tempdir().unwrap();
        let backups = Backups::new(folder.path(), &folder.path().join("backups"));
        assert_eq!(backups.until_next().unwrap(), Duration::ZERO);
        let put = |hours: i64, reason| {
            let made_at = Timestamp::now() - SignedDuration::from_hours(hours);
            let path = backups.folder.join(Backup::new(made_at, reason).name);
            fs::write(&path, "").unwrap();
            path
        };
        put(1, Reason::Manual);
        assert_eq!(backups.until_next().unwrap(), Duration::ZERO);
        put(25, Reason::Daily);
        assert_eq!(backups.until_next().unwrap(), Duration::ZERO);
        let last = put(20, Reason::Daily);
        let wait = backups.until_next().unwrap();
        assert!(wait > HOUR * 3 && wait <= HOUR * 4, "{wait:?}");
        fs::remove_file(last).unwrap();
        put(-48, Reason::Daily);
        assert_eq!(
            backups.until_next().unwrap(),
            Duration::ZERO,
            "a wrong clock"
        );
        put(0, Reason::Daily);
        assert!(backups.until_next().unwrap() > HOUR * 23);
    }

    #[tokio::test]
    async fn a_missing_folder_of_the_user_is_a_problem() {
        let folder = tempfile::tempdir().unwrap();
        let backups = Backups::new(folder.path(), &folder.path().join("disk"));
        let database = Database::open(&backups.database()).await.unwrap();
        backups.create_daily(&database).await;
        assert!(!backups.folder.exists());
        let jobs = database.finished_jobs(bayun_storage::JobFilter::default(), 9);
        let jobs = jobs.await.unwrap();
        let bayun_storage::FinishedWork::Backup(job) = &jobs[0].work else {
            panic!("not a backup");
        };
        assert_eq!(job.error.as_deref(), Some("folder_unavailable"));
        database.close().await;
    }

    /// A database made by a version with only the first migrations.
    async fn old_database(path: &Path) {
        let migrations = tempfile::tempdir().unwrap();
        let all = Path::new(env!("CARGO_MANIFEST_DIR")).join("../storage/migrations");
        for file in fs::read_dir(all).unwrap() {
            let file = file.unwrap();
            if file.file_name().to_str().unwrap() < "0009" {
                fs::copy(file.path(), migrations.path().join(file.file_name())).unwrap();
            }
        }
        let options = SqliteConnectOptions::new().filename(path);
        let options = options.create_if_missing(true);
        let mut connection = SqliteConnection::connect_with(&options).await.unwrap();
        let migrator = Migrator::new(migrations.path()).await.unwrap();
        migrator.run(&mut connection).await.unwrap();
        connection.close().await.unwrap();
    }

    #[tokio::test]
    async fn an_update_copies_the_old_database_first() {
        let folder = tempfile::tempdir().unwrap();
        let disk = folder.path().join("disk");
        let backups = Backups::new(folder.path(), &disk);
        let path = backups.database();
        old_database(&path).await;

        let error = crate::open_database(&backups).await.err().unwrap();
        assert!(matches!(error, crate::ServerError::BeforeUpdate(_)));
        assert_eq!(outdated_version(&path).await.unwrap(), Some(8), "unchanged");

        fs::create_dir(disk).unwrap();
        for _ in 0..2 {
            crate::open_database(&backups).await.unwrap().close().await;
        }
        assert_eq!(outdated_version(&path).await.unwrap(), None);
        let made = backups.list().unwrap();
        assert_eq!((made.len(), made[0].0.reason), (1, Reason::Update));

        // The old version can use it again, and the new one updates it again.
        backups.restore(&made[0].0.name).await.unwrap();
        assert_eq!(outdated_version(&path).await.unwrap(), Some(8));
        crate::open_database(&backups).await.unwrap().close().await;
    }

    #[tokio::test]
    async fn failed_updates_leave_the_older_copies() {
        let folder = tempfile::tempdir().unwrap();
        let backups = Backups::new(folder.path(), &folder.path().join("backups"));
        old_database(&backups.database()).await;
        let options = SqliteConnectOptions::new().filename(backups.database());
        let mut connection = SqliteConnection::connect_with(&options).await.unwrap();
        // The next migration needs this table.
        sqlx::raw_sql("DROP TABLE progress")
            .execute(&mut connection)
            .await
            .unwrap();
        connection.close().await.unwrap();
        backups.list().unwrap();
        for day in 1..=3 {
            let name = format!("bayun-2026-11-0{day}T021500Z-before-update.db");
            fs::write(backups.folder.join(name), "").unwrap();
        }
        let before = backups.list().unwrap();
        for _ in 0..4 {
            assert!(crate::open_database(&backups).await.is_err());
        }
        assert_eq!(backups.list().unwrap(), before);
    }

    #[tokio::test]
    async fn a_restored_database_is_the_copy() {
        let folder = tempfile::tempdir().unwrap();
        let backups = Backups::new(folder.path(), &folder.path().join("backups"));
        let path = backups.database();
        let database = Database::open(&path).await.unwrap();
        database.add_admin("tavi", "hash", "Tavi").await.unwrap();
        // The writes above are still in the second file.
        let backup = backups.create(Reason::Manual).await.unwrap();
        let another = backups.create(Reason::Manual).await.unwrap();
        assert_ne!(backup, another);
        database.add_admin("mira", "hash", "Mira").await.unwrap();
        let wal = fs::read(with_suffix(&path, "-wal")).unwrap();
        assert_ne!(wal.len(), 0);
        database.close().await;

        // The server was killed, so its newest changes stayed in the second file.
        fs::write(with_suffix(&path, "-wal"), wal).unwrap();
        fs::write(&path, "damaged").unwrap();
        let replaced = backups.restore(&backup.name).await.unwrap().unwrap();
        let replaced = folder.path().join(replaced);
        assert_eq!(fs::read(&replaced).unwrap(), b"damaged");
        assert!(with_suffix(&replaced, "-wal").exists());
        assert!(!with_suffix(&path, "-wal").exists());
        let database = Database::open(&path).await.unwrap();
        assert!(database.add_admin("tavi", "hash", "Tavi").await.is_err());
        database.add_admin("mira", "hash", "Mira").await.unwrap();
        database.close().await;

        // A damaged copy leaves the database alone.
        let before = fs::read(&path).unwrap();
        let bad = backups.folder.join(&another.name);
        let mut bytes = fs::read(&bad).unwrap();
        let half = bytes.len() / 2;
        bytes[half..].fill(7);
        fs::write(&bad, bytes).unwrap();
        for name in [&*another.name, "bayun.db", "../bayun.db"] {
            assert!(backups.restore(name).await.is_err(), "{name}");
        }
        assert_eq!(fs::read(&path).unwrap(), before);
        assert!(!with_suffix(&path, ".new").exists());
        fs::remove_file(&path).unwrap();
        assert_eq!(backups.restore(&backup.name).await.unwrap(), None);
    }
}
