// SPDX-License-Identifier: AGPL-3.0-only

//! Starting and stopping the real program.

use std::{
    error::Error,
    io::{BufRead, BufReader, Read, Write},
    net::TcpStream,
    path::Path,
    process::{Child, Command, Stdio},
};

type TestResult = Result<(), Box<dyn Error>>;

fn bayun(data_dir: &Path) -> Command {
    let mut command = Command::new(env!("CARGO_BIN_EXE_bayun"));
    command
        .env("BAYUN_DATA_DIR", data_dir)
        .env("BAYUN_LISTEN", "127.0.0.1:0")
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());
    command
}

/// Stops the server when a test fails.
struct Server(Child);

impl Drop for Server {
    fn drop(&mut self) {
        let _ = self.0.kill();
        let _ = self.0.wait();
    }
}

#[test]
fn it_answers_and_stops_when_asked() -> TestResult {
    // Ctrl+C and `docker stop`.
    for signal in ["-INT", "-TERM"] {
        answers_until(signal)?;
    }
    Ok(())
}

#[cfg_attr(windows, expect(unused_variables, reason = "Windows has no signals"))]
fn answers_until(signal: &str) -> TestResult {
    let folder = tempfile::tempdir()?;
    let mut server = Server(bayun(folder.path()).spawn()?);
    let mut logs = BufReader::new(server.0.stdout.take().ok_or("no output")?);
    let mut line = String::new();
    while !line.contains("listening on") {
        line.clear();
        assert_ne!(logs.read_line(&mut line)?, 0, "the server stopped");
    }
    let (_, address) = line.trim_end().split_once("http://").ok_or("no address")?;
    // A copy that is still being made could keep the second file of the database.
    let mut line = String::new();
    while !line.contains("made a backup") {
        line.clear();
        assert_ne!(logs.read_line(&mut line)?, 0, "the server stopped");
    }

    let mut connection = TcpStream::connect(address)?;
    connection.write_all(b"GET /health HTTP/1.1\r\nHost: bayun\r\nConnection: close\r\n\r\n")?;
    let mut answer = String::new();
    connection.read_to_string(&mut answer)?;
    assert!(answer.starts_with("HTTP/1.1 200 OK"), "{answer}");
    assert!(folder.path().join("bayun.db").is_file());

    #[cfg(unix)]
    {
        let id = server.0.id().to_string();
        assert!(Command::new("kill").args([signal, &id]).status()?.success());
        assert!(server.0.wait()?.success());
        assert!(!folder.path().join("bayun.db-wal").exists(), "not closed");
    }
    Ok(())
}

#[test]
fn administrators_are_managed_with_commands() -> TestResult {
    let folder = tempfile::tempdir()?;
    let admin = |arguments: [&str; 2], password: &str| -> Result<_, Box<dyn Error>> {
        let mut command = bayun(folder.path());
        command.arg("admin").args(arguments).stdin(Stdio::piped());
        let mut child = command.spawn()?;
        let mut input = child.stdin.take().ok_or("no input")?;
        // It fails when the program stops before it reads the password.
        let _ = writeln!(input, "{password}");
        drop(input);
        let output = child.wait_with_output()?;
        Ok((output.status.success(), String::from_utf8(output.stderr)?))
    };

    let (_, error) = admin(["reset-password", "tavi"], "long enough")?;
    assert!(error.contains("no account tavi"), "{error}");
    let (_, error) = admin(["create", "tavi"], "short")?;
    assert!(error.contains("at least 8 characters"), "{error}");
    assert_eq!(
        admin(["create", "tavi"], "long enough")?,
        (true, String::new())
    );
    let (_, error) = admin(["create", "tavi"], "long enough")?;
    assert!(error.contains("this login is taken"), "{error}");
    let changed = admin(["reset-password", "tavi"], "even longer")?;
    assert_eq!(changed, (true, String::new()));
    let (_, error) = admin(["delete", "tavi"], "")?;
    assert!(error.contains("unknown arguments"), "{error}");
    Ok(())
}

#[test]
fn a_link_connects_a_device_once() -> TestResult {
    let folder = tempfile::tempdir()?;
    let mut create = bayun(folder.path())
        .args(["admin", "create", "tavi"])
        .stdin(Stdio::piped())
        .spawn()?;
    writeln!(create.stdin.take().ok_or("no input")?, "long enough")?;
    assert!(create.wait()?.success());

    let mut server = Server(bayun(folder.path()).spawn()?);
    let mut logs = BufReader::new(server.0.stdout.take().ok_or("no output")?);
    let mut line = String::new();
    while !line.contains("listening on") {
        line.clear();
        assert_ne!(logs.read_line(&mut line)?, 0, "the server stopped");
    }
    let (_, address) = line.trim_end().split_once("http://").ok_or("no address")?;
    let pair = |arguments: &[&str]| -> Result<_, Box<dyn Error>> {
        let output = bayun(folder.path())
            .args(["admin", "pair"])
            .args(arguments)
            .output()?;
        let error = String::from_utf8(output.stderr)?;
        Ok((String::from_utf8(output.stdout)?, error))
    };
    let send = |code: &str| -> Result<String, Box<dyn Error>> {
        let body = format!(r#"{{"code":"{code}"}}"#);
        let mut connection = TcpStream::connect(address)?;
        write!(
            connection,
            "POST /api/v1/tokens/pair HTTP/1.1\r\nHost: bayun\r\nConnection: close\r\n\
             Content-Type: application/json\r\nContent-Length: {}\r\n\r\n{body}",
            body.len()
        )?;
        let mut answer = String::new();
        connection.read_to_string(&mut answer)?;
        Ok(answer)
    };

    let (text, error) = pair(&["tavi", "http://home.example.org:7296/"])?;
    let (_, code) = text
        .trim_end()
        .split_once("\nhttp://home.example.org:7296/connect#")
        .ok_or(format!("no link in {text}{error}"))?;
    let answer = send(code)?;
    assert!(answer.starts_with("HTTP/1.1 201"), "{answer}");
    // The only profile of the account.
    assert!(answer.contains(r#""profile_id":"1""#), "{answer}");
    assert!(send(code)?.starts_with("HTTP/1.1 401"), "used twice");

    let (_, error) = pair(&["mira", "http://home.example.org"])?;
    assert!(error.contains("no account mira"), "{error}");
    let (_, error) = pair(&["tavi", "home.example.org"])?;
    assert!(error.contains("has to look like"), "{error}");
    let (_, error) = pair(&["tavi", "http://home.example.org", "Mira"])?;
    assert!(error.contains("no profile Mira"), "{error}");
    Ok(())
}

#[test]
fn backups_are_made_and_restored_with_commands() -> TestResult {
    let folder = tempfile::tempdir()?;
    let run = |arguments: &[&str]| -> Result<_, Box<dyn Error>> {
        let output = bayun(folder.path()).args(arguments).output()?;
        let error = String::from_utf8(output.stderr)?;
        Ok((String::from_utf8(output.stdout)?, error))
    };
    let (_, error) = run(&["backup", "create"])?;
    assert!(error.contains("there is no database"), "{error}");
    assert!(!folder.path().join("bayun.db").exists());

    let mut server = Server(bayun(folder.path()).spawn()?);
    let mut logs = BufReader::new(server.0.stdout.take().ok_or("no output")?);
    let mut line = String::new();
    while !line.contains("made a backup") {
        line.clear();
        assert_ne!(logs.read_line(&mut line)?, 0, "the server stopped");
    }
    let (made, error) = run(&["backup", "create"])?;
    let name = made.trim_end().rsplit(' ').next().ok_or("no name")?;
    assert!(name.ends_with("-manual.db"), "{made}{error}");
    let (list, _) = run(&["backup", "list"])?;
    assert_eq!(list.lines().count(), 2, "{list}");
    assert!(
        list.contains(name) && list.contains("-daily.db  "),
        "{list}"
    );
    let (_, error) = run(&["backup", "restore", name])?;
    assert!(error.contains("stop it first"), "{error}");

    drop(server);
    let (restored, error) = run(&["backup", "restore", name])?;
    assert!(
        restored.contains("is now bayun-replaced-"),
        "{restored}{error}"
    );
    let (_, error) = run(&["backup", "restore", "bayun.db"])?;
    assert!(error.contains("there is no backup bayun.db"), "{error}");
    Ok(())
}

#[test]
fn a_failed_start_says_why() -> TestResult {
    let folder = tempfile::tempdir()?;
    let missing = folder.path().join("missing");
    let output = bayun(&missing).output()?;
    assert_eq!(output.status.code(), Some(1));
    assert!(String::from_utf8(output.stderr)?.contains("missing doesn't exist"));
    assert!(!missing.exists());

    std::fs::write(folder.path().join("bayun.db"), "this is not a database")?;
    let output = bayun(folder.path()).output()?;
    assert_eq!(output.status.code(), Some(1));
    let message = String::from_utf8(output.stderr)?;
    assert!(message.contains("file is not a database"), "{message}");
    Ok(())
}
