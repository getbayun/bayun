// SPDX-License-Identifier: AGPL-3.0-only

use std::{
    ffi::OsString,
    net::{IpAddr, SocketAddr},
    path::PathBuf,
};

use tracing::Level;

const DATA_DIR: &str = "BAYUN_DATA_DIR";
const CACHE_DIR: &str = "BAYUN_CACHE_DIR";
const BACKUP_DIR: &str = "BAYUN_BACKUP_DIR";
const WEB_DIR: &str = "BAYUN_WEB_DIR";
const LISTEN: &str = "BAYUN_LISTEN";
const TRUSTED_PROXIES: &str = "BAYUN_TRUSTED_PROXIES";
const LOG: &str = "BAYUN_LOG";

/// What the server needs before it opens the database (ADR-0072).
#[derive(Debug, PartialEq, Eq)]
pub(crate) struct Settings {
    /// Holds the database and everything that can't be rebuilt.
    pub(crate) data_dir: PathBuf,
    /// Holds thumbnails and can be deleted.
    pub(crate) cache_dir: PathBuf,
    /// Holds copies of the database, best on another disk.
    pub(crate) backup_dir: PathBuf,
    /// Holds the web app. Without it the server has only the API.
    pub(crate) web_dir: Option<PathBuf>,
    pub(crate) listen: SocketAddr,
    /// Proxies whose `X-Forwarded-For` is believed.
    pub(crate) trusted_proxies: Vec<IpAddr>,
    pub(crate) log: Level,
}

#[derive(Debug, PartialEq, Eq, thiserror::Error)]
pub(crate) enum SettingsError {
    #[error("{DATA_DIR} is missing, set it to the folder for the database")]
    NoDataDir,
    #[error("{0} is not a setting of this version, check its name")]
    Unknown(String),
    #[error("{LISTEN} has to be an IP address with a port, such as 127.0.0.1:7296")]
    Listen,
    #[error("{TRUSTED_PROXIES} has to be a list of IP addresses with commas between them")]
    TrustedProxies,
    #[error("{LOG} has to be error, warn, info, debug or trace")]
    Log,
}

impl Settings {
    /// Reads the settings from environment variables. Others are ignored.
    pub(crate) fn read(
        variables: impl IntoIterator<Item = (OsString, OsString)>,
    ) -> Result<Self, SettingsError> {
        let mut data_dir = PathBuf::new();
        let mut cache_dir = PathBuf::new();
        let mut backup_dir = PathBuf::new();
        let mut web_dir = None;
        let mut listen = SocketAddr::from(([127, 0, 0, 1], 7296));
        let mut trusted_proxies = Vec::new();
        let mut log = Level::INFO;
        for (name, value) in variables {
            let text = value.to_str();
            match &*name.to_string_lossy() {
                DATA_DIR => data_dir = value.into(),
                CACHE_DIR => cache_dir = value.into(),
                BACKUP_DIR => backup_dir = value.into(),
                WEB_DIR => web_dir = (!value.is_empty()).then(|| value.into()),
                LISTEN => {
                    let address = text.and_then(|text| text.parse().ok());
                    listen = address.ok_or(SettingsError::Listen)?;
                }
                TRUSTED_PROXIES => {
                    let list = text.ok_or(SettingsError::TrustedProxies)?;
                    trusted_proxies = list
                        .split(',')
                        .map(|address| address.trim().parse())
                        .collect::<Result<_, _>>()
                        .map_err(|_| SettingsError::TrustedProxies)?;
                }
                LOG => {
                    let level = text.and_then(|text| text.parse().ok());
                    log = level.ok_or(SettingsError::Log)?;
                }
                name if name.starts_with("BAYUN_") => {
                    return Err(SettingsError::Unknown(name.into()));
                }
                _ => {}
            }
        }
        if data_dir.as_os_str().is_empty() {
            return Err(SettingsError::NoDataDir);
        }
        if cache_dir.as_os_str().is_empty() {
            cache_dir = data_dir.join("cache");
        }
        if backup_dir.as_os_str().is_empty() {
            backup_dir = data_dir.join("backups");
        }
        Ok(Self {
            data_dir,
            cache_dir,
            backup_dir,
            web_dir,
            listen,
            trusted_proxies,
            log,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn read(variables: &[(&str, &str)]) -> Result<Settings, SettingsError> {
        let variables = variables.iter();
        Settings::read(variables.map(|(name, value)| (name.into(), value.into())))
    }

    #[test]
    fn only_the_data_folder_is_required() {
        let settings = read(&[("PATH", "/bin"), (DATA_DIR, "/data")]).unwrap();
        assert_eq!(settings.data_dir, PathBuf::from("/data"));
        assert_eq!(settings.cache_dir, PathBuf::from("/data").join("cache"));
        assert_eq!(settings.backup_dir, PathBuf::from("/data").join("backups"));
        assert_eq!(settings.listen.to_string(), "127.0.0.1:7296");
        assert_eq!(settings.log, Level::INFO);
        assert_eq!(settings.web_dir, None);

        let settings = read(&[(DATA_DIR, "/data"), (LISTEN, "[::]:80"), (LOG, "debug")]).unwrap();
        assert_eq!(settings.listen.to_string(), "[::]:80");
        assert_eq!(settings.log, Level::DEBUG);

        let settings = read(&[(DATA_DIR, "/data"), (TRUSTED_PROXIES, "10.0.0.1, ::1")]).unwrap();
        assert_eq!(settings.trusted_proxies.len(), 2);

        let folders = [
            (CACHE_DIR, "/cache"),
            (BACKUP_DIR, "/b"),
            (WEB_DIR, "/web"),
            (DATA_DIR, "/data"),
        ];
        let settings = read(&folders).unwrap();
        assert_eq!(settings.cache_dir, PathBuf::from("/cache"));
        assert_eq!(settings.backup_dir, PathBuf::from("/b"));
        assert_eq!(settings.web_dir, Some(PathBuf::from("/web")));
    }

    #[test]
    fn mistakes_stop_the_start() {
        let unknown = SettingsError::Unknown("BAYUN_COLOUR".into());
        for (name, value, error) in [
            (DATA_DIR, "", SettingsError::NoDataDir),
            ("BAYUN_COLOUR", "0.0.0.0:80", unknown),
            (LISTEN, "7296", SettingsError::Listen),
            (
                TRUSTED_PROXIES,
                "10.0.0.1,proxy",
                SettingsError::TrustedProxies,
            ),
            (LOG, "loud", SettingsError::Log),
        ] {
            assert_eq!(read(&[(DATA_DIR, "/data"), (name, value)]), Err(error));
        }
        assert_eq!(read(&[]), Err(SettingsError::NoDataDir));
    }
}
