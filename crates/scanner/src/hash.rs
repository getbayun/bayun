// SPDX-License-Identifier: AGPL-3.0-only

use std::{fs::File, io, path::Path};

use crate::walk::Stamp;

/// The BLAKE3 hash of a whole file as hexadecimal text. Fails when the file isn't
/// the expected one or changes while it is read.
pub(crate) fn hash_file(path: &Path, expected: Stamp) -> io::Result<String> {
    let mut hasher = blake3::Hasher::new();
    hasher.update_reader(File::open(path)?)?;
    if Stamp::read(path)? != expected {
        return Err(io::Error::other("the file changed while it was read"));
    }
    Ok(hasher.finalize().to_hex().to_string())
}
