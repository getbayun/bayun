// SPDX-License-Identifier: AGPL-3.0-only

use std::io::{self, Read, Seek};

use zip::{CompressionMethod, ZipArchive, result::ZipError};

use crate::{ComicInfo, ComicInfoError, image_size, natural::natural_cmp};

/// More than any real comic has. A long webtoon has a few thousand images.
const MAX_ENTRIES: usize = 50_000;
/// A real file has a few kilobytes, up to several hundred with data about every page.
const MAX_COMIC_INFO_BYTES: u64 = 4 * 1024 * 1024;
/// The largest page among 58,000 real ones had 41 MB.
const MAX_PAGE_BYTES: u64 = 100 * 1024 * 1024;
/// How much of an image to read for its dimensions. A JPEG can have a preview or a colour
/// profile before them, so there is a second try.
const HEADER_BYTES: [u64; 2] = [64 * 1024, 1024 * 1024];
/// The extensions of images and their media types.
const IMAGE_TYPES: [(&str, &str); 7] = [
    ("jpg", "image/jpeg"),
    ("jpeg", "image/jpeg"),
    ("png", "image/png"),
    ("webp", "image/webp"),
    ("gif", "image/gif"),
    ("avif", "image/avif"),
    ("jxl", "image/jxl"),
];

/// A CBZ after reading its list of files.
#[derive(Debug)]
pub struct Cbz {
    /// Recognises the same archive in another place (ADR-0069). Missing when the
    /// list can't be read.
    pub fingerprint: Option<String>,
    /// What is needed to show the comic.
    pub content: Result<CbzContent, CbzError>,
}

/// What the server needs to know about a CBZ to show it without opening it again.
#[derive(Debug)]
pub struct CbzContent {
    /// The pages in reading order. Never empty.
    pub pages: Vec<CbzPage>,
    /// The metadata, if the archive has any. An error here doesn't spoil the comic.
    pub info: Result<Option<ComicInfo>, ComicInfoError>,
}

/// An image in the archive.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CbzPage {
    /// The place in the archive's list of files, which finds the image without its name.
    pub entry: u32,
    /// The path inside the archive.
    pub name: String,
}

/// Why a comic can't be read.
#[derive(Debug, thiserror::Error)]
#[non_exhaustive]
pub enum CbzError {
    /// The disk or network failed. The file itself may be fine.
    #[error("the file can't be read")]
    Io(#[source] io::Error),
    /// The archive is damaged or isn't a ZIP file.
    #[error("the archive is damaged")]
    Damaged(#[source] ZipError),
    /// The pages are protected with a password.
    #[error("the archive needs a password")]
    Encrypted,
    /// The pages are packed with a method other than Deflate.
    #[error("the compression method {0} isn't supported")]
    Compression(CompressionMethod),
    /// The archive holds more files than any real comic.
    #[error("the archive has too many files")]
    TooManyEntries,
    /// There are no images in the archive.
    #[error("the archive has no pages")]
    NoPages,
}

/// Why a page can't be read.
#[derive(Debug, thiserror::Error)]
#[non_exhaustive]
pub enum PageError {
    /// The disk or network failed. The page itself may be fine.
    #[error("the file can't be read")]
    Io(#[source] io::Error),
    /// The archive isn't the one whose list of pages is known.
    #[error("the archive has changed")]
    Changed,
    /// The image is damaged.
    #[error("the page is damaged")]
    Damaged(#[source] ZipError),
    /// The image takes more memory than any real page.
    #[error("the page is too large")]
    TooLarge,
}

impl From<ZipError> for PageError {
    fn from(error: ZipError) -> Self {
        match error {
            ZipError::Io(error) if disk_failed(&error) => Self::Io(error),
            error => Self::Damaged(error),
        }
    }
}

impl From<ZipError> for CbzError {
    fn from(error: ZipError) -> Self {
        match error {
            ZipError::Io(error) if disk_failed(&error) => Self::Io(error),
            error => Self::Damaged(error),
        }
    }
}

/// Tells an error of the system from one caused by the contents of the file.
fn disk_failed(error: &io::Error) -> bool {
    error.raw_os_error().is_some()
}

/// Lists the pages of a comic and reads its metadata. Images aren't unpacked.
pub fn read_cbz(reader: impl Read + Seek) -> Cbz {
    match ZipArchive::new(reader) {
        Ok(mut archive) => Cbz {
            fingerprint: fingerprint(&archive).ok(),
            content: read_content(&mut archive, MAX_ENTRIES),
        },
        Err(error) => Cbz {
            fingerprint: None,
            content: Err(error.into()),
        },
    }
}

/// Unpacks one image. `entry` is its place in the archive with this fingerprint, and
/// another archive can have a different image there.
///
/// # Errors
///
/// When the archive isn't the same any more or the image can't be read whole.
pub fn read_page(
    reader: impl Read + Seek,
    expected: &str,
    entry: u32,
) -> Result<Vec<u8>, PageError> {
    read_page_up_to(reader, expected, entry, MAX_PAGE_BYTES)
}

fn read_page_up_to(
    reader: impl Read + Seek,
    expected: &str,
    entry: u32,
    max_bytes: u64,
) -> Result<Vec<u8>, PageError> {
    let mut archive = open(reader, expected)?;
    let entry = usize::try_from(entry).map_err(|_| PageError::Changed)?;
    let file = archive.by_index(entry)?;
    // The size declared in the archive can lie, so the limit is also on the bytes read.
    let size = file.size();
    if size > max_bytes {
        return Err(PageError::TooLarge);
    }
    let mut bytes = Vec::with_capacity(usize::try_from(size).unwrap_or_default());
    file.take(max_bytes + 1)
        .read_to_end(&mut bytes)
        .map_err(ZipError::Io)?;
    if bytes.len() as u64 > max_bytes {
        return Err(PageError::TooLarge);
    }
    Ok(bytes)
}

/// Opens the archive with this fingerprint.
fn open<R: Read + Seek>(reader: R, expected: &str) -> Result<ZipArchive<R>, PageError> {
    // Its list could be read during the scan, so a damaged one means another file.
    let changed = |error| match PageError::from(error) {
        PageError::Damaged(_) => PageError::Changed,
        error => error,
    };
    let archive = ZipArchive::new(reader).map_err(changed)?;
    if fingerprint(&archive).map_err(changed)? != expected {
        return Err(PageError::Changed);
    }
    Ok(archive)
}

/// Reads the width and height of images from their headers. A size is missing when the
/// image is damaged or unknown. Ends early when `is_stopped` says so.
///
/// # Errors
///
/// When the file can't be read or isn't the archive with this fingerprint.
pub fn page_sizes(
    reader: impl Read + Seek,
    expected: &str,
    entries: &[u32],
    is_stopped: impl Fn() -> bool,
) -> Result<Vec<Option<(u32, u32)>>, PageError> {
    let mut archive = open(reader, expected)?;
    let mut sizes = Vec::with_capacity(entries.len());
    for entry in entries {
        if is_stopped() {
            break;
        }
        sizes.push(match page_size(&mut archive, *entry) {
            Ok(size) => size,
            Err(PageError::Io(error)) => return Err(PageError::Io(error)),
            Err(_) => None,
        });
    }
    Ok(sizes)
}

fn page_size<R: Read + Seek>(
    archive: &mut ZipArchive<R>,
    entry: u32,
) -> Result<Option<(u32, u32)>, PageError> {
    let entry = usize::try_from(entry).map_err(|_| PageError::Changed)?;
    let mut file = archive.by_index(entry)?;
    let mut start = Vec::new();
    for bytes in HEADER_BYTES {
        let more = bytes - start.len() as u64;
        let read = file.by_ref().take(more).read_to_end(&mut start);
        read.map_err(ZipError::Io)?;
        let size = image_size(&start);
        if size.is_some() || (start.len() as u64) < bytes {
            return Ok(size);
        }
    }
    Ok(None)
}

/// A hash of the archive's list: the name, size and checksum of every file. The
/// files themselves aren't read. `zip1` is the kind of the fingerprint. When the
/// recipe changes, it has to change too.
fn fingerprint<R: Read + Seek>(archive: &ZipArchive<R>) -> Result<String, ZipError> {
    let mut hasher = blake3::Hasher::new();
    for entry in 0..archive.len() {
        let file = archive.by_index_data(entry)?;
        let name = file.name_raw();
        // The length keeps the end of a name apart from what comes next.
        hasher.update(&(name.len() as u64).to_le_bytes());
        hasher.update(name);
        hasher.update(&file.size().to_le_bytes());
        hasher.update(&file.crc32().to_le_bytes());
    }
    Ok(format!("zip1:{}", hasher.finalize().to_hex()))
}

fn read_content(
    archive: &mut ZipArchive<impl Read + Seek>,
    max_entries: usize,
) -> Result<CbzContent, CbzError> {
    if archive.len() > max_entries {
        return Err(CbzError::TooManyEntries);
    }

    let mut pages = Vec::new();
    let mut info_entry: Option<(usize, usize)> = None;
    for entry in 0..archive.len() {
        let file = archive.by_index_data(entry)?;
        if file.is_dir() {
            continue;
        }
        let name = match file.name() {
            Ok(name) => name.replace('\\', "/"),
            Err(_) => String::from_utf8_lossy(file.name_raw()).replace('\\', "/"),
        };
        if is_page(&name) {
            if file.encrypted() {
                return Err(CbzError::Encrypted);
            }
            let method = file.compression();
            if !matches!(
                method,
                CompressionMethod::Stored | CompressionMethod::Deflated
            ) {
                return Err(CbzError::Compression(method));
            }
            let entry = u32::try_from(entry).map_err(|_| CbzError::TooManyEntries)?;
            pages.push(CbzPage { entry, name });
        } else if file_name(&name).eq_ignore_ascii_case("ComicInfo.xml") {
            // Some archives keep everything in one folder. The outermost file wins.
            let depth = name.matches('/').count();
            if info_entry.is_none_or(|(_, best)| depth < best) {
                info_entry = Some((entry, depth));
            }
        }
    }
    if pages.is_empty() {
        return Err(CbzError::NoPages);
    }
    pages.sort_by(|a, b| natural_cmp(&a.name, &b.name));

    let info = info_entry
        .map(|(entry, _)| read_comic_info(archive, entry))
        .transpose();
    match info {
        Err(ComicInfoError::Unpack(error)) if disk_failed(&error) => Err(CbzError::Io(error)),
        info => Ok(CbzContent { pages, info }),
    }
}

fn read_comic_info(
    archive: &mut ZipArchive<impl Read + Seek>,
    entry: usize,
) -> Result<ComicInfo, ComicInfoError> {
    let file = archive.by_index(entry).map_err(|error| match error {
        // Unpacked by hand, because a conversion would hide the system's error code.
        ZipError::Io(error) => ComicInfoError::Unpack(error),
        error => ComicInfoError::Unpack(error.into()),
    })?;
    // The size declared in the archive can lie, so the limit is on the bytes read.
    let mut bytes = Vec::new();
    file.take(MAX_COMIC_INFO_BYTES + 1)
        .read_to_end(&mut bytes)
        .map_err(ComicInfoError::Unpack)?;
    if bytes.len() as u64 > MAX_COMIC_INFO_BYTES {
        return Err(ComicInfoError::TooLarge);
    }
    ComicInfo::parse(&bytes)
}

/// Whether the path is an image that belongs to the comic. Systems add their own
/// hidden files to archives, for example `__MACOSX/._01.jpg`.
fn is_page(path: &str) -> bool {
    let hidden = path
        .split('/')
        .any(|part| part.starts_with('.') || part == "__MACOSX");
    image_type(path).is_some() && !hidden
}

/// The media type of an image, from its extension.
#[must_use]
pub fn image_type(path: &str) -> Option<&'static str> {
    let (_, extension) = file_name(path).rsplit_once('.')?;
    let mut types = IMAGE_TYPES.iter();
    let known = types.find(|(known, _)| extension.eq_ignore_ascii_case(known));
    known.map(|(_, media_type)| *media_type)
}

fn file_name(path: &str) -> &str {
    path.rsplit('/').next().unwrap_or(path)
}

#[cfg(test)]
mod tests {
    use std::io::{Cursor, SeekFrom, Write};

    use proptest::prelude::*;
    use zip::{ZipWriter, unstable::write::FileOptionsExt, write::SimpleFileOptions};

    use super::*;

    fn archive_with(files: &[(&str, &[u8])], options: SimpleFileOptions) -> Vec<u8> {
        let mut writer = ZipWriter::new(Cursor::new(Vec::new()));
        for (name, content) in files {
            writer.start_file(*name, options).unwrap();
            writer.write_all(content).unwrap();
        }
        writer.finish().unwrap().into_inner()
    }

    fn archive(files: &[(&str, &[u8])]) -> Vec<u8> {
        archive_with(files, SimpleFileOptions::default())
    }

    fn read(bytes: &[u8]) -> Result<CbzContent, CbzError> {
        read_cbz(Cursor::new(bytes)).content
    }

    fn fingerprint(bytes: &[u8]) -> Option<String> {
        read_cbz(Cursor::new(bytes)).fingerprint
    }

    fn names(content: &CbzContent) -> Vec<&str> {
        content
            .pages
            .iter()
            .map(|page| page.name.as_str())
            .collect()
    }

    #[test]
    fn pages_are_in_reading_order_and_point_to_their_entries() {
        let bytes = archive(&[("p10.jpg", b"ten"), ("p2.PNG", b"two"), ("p1.webp", b"one")]);

        let content = read(&bytes).unwrap();

        assert_eq!(names(&content), ["p1.webp", "p2.PNG", "p10.jpg"]);
        let entries: Vec<_> = content.pages.iter().map(|page| page.entry).collect();
        assert_eq!(entries, [2, 1, 0]);
        assert!(matches!(content.info, Ok(None)));
    }

    #[test]
    fn a_volume_made_of_chapter_folders_is_read_in_order() {
        let bytes = archive(&[
            ("Chapter 10/001.jxl", b""),
            ("Chapter 2/002.JXL", b""),
            ("Chapter 2/001.jxl", b""),
            ("cover.jxl", b""),
        ]);
        assert_eq!(
            names(&read(&bytes).unwrap()),
            [
                "cover.jxl",
                "Chapter 2/001.jxl",
                "Chapter 2/002.JXL",
                "Chapter 10/001.jxl"
            ]
        );
    }

    #[test]
    fn dimensions_come_from_the_start_of_each_image() {
        let mut gif = b"GIF89a".to_vec();
        gif.extend([44, 1, 88, 2, 0, 0, 0]);
        // 700 × 900 after a preview of 200 kB.
        let mut jpeg = vec![0xff, 0xd8];
        for _ in 0..4 {
            jpeg.extend([0xff, 0xe2, 0xc3, 0x50]);
            jpeg.resize(jpeg.len() + 49_998, 0);
        }
        jpeg.extend([0xff, 0xc0, 0, 17, 8, 3, 132, 2, 188, 3]);
        jpeg.extend([1, 0x11, 0, 2, 0x11, 0, 3, 0x11, 0]);
        let mut empty = gif.clone();
        empty[6..8].fill(0);
        let images: [(&str, &[u8]); 5] = [
            ("1.gif", &gif),
            ("2.jpg", &jpeg),
            ("3.jpg", b"not an image"),
            ("4.gif", &empty),
            ("5.jpg", b""),
        ];
        let bytes = archive(&images);
        let expected = fingerprint(&bytes).unwrap();
        let sizes = |fingerprint: &str, entries: &[u32], is_stopped: bool| {
            page_sizes(Cursor::new(&bytes), fingerprint, entries, || is_stopped)
        };

        let read = sizes(&expected, &[1, 0, 2, 3, 4, 9], false).unwrap();
        assert_eq!(read[..2], [Some((700, 900)), Some((300, 600))]);
        assert_eq!(read[2..], [None; 4]);
        assert_eq!(sizes(&expected, &[0], true).unwrap(), []);
        let other = sizes("zip1:other", &[0], false);
        assert!(matches!(other, Err(PageError::Changed)));
    }

    #[test]
    fn only_images_of_the_comic_are_pages() {
        let bytes = archive(&[
            ("Comic/01.jpg", b""),
            ("Comic/Thumbs.db", b""),
            ("Comic/notes.txt", b""),
            ("Comic/.hidden.jpg", b""),
            ("__MACOSX/Comic/._01.jpg", b""),
            ("jpg", b""),
        ]);
        assert_eq!(names(&read(&bytes).unwrap()), ["Comic/01.jpg"]);
    }

    #[test]
    fn the_outermost_metadata_is_read() {
        let inner: &[u8] = b"<ComicInfo><Title>Inner</Title></ComicInfo>";
        let outer: &[u8] = b"<ComicInfo><Title>Outer</Title></ComicInfo>";
        let bytes = archive(&[
            ("a/ComicInfo.xml", inner),
            ("comicinfo.xml", outer),
            ("1.jpg", b""),
        ]);
        let info = read(&bytes).unwrap().info.unwrap().unwrap();
        assert_eq!(info.title.as_deref(), Some("Outer"));
    }

    #[test]
    fn broken_metadata_does_not_spoil_the_comic() {
        let content = read(&archive(&[("ComicInfo.xml", b"<Comic"), ("1.jpg", b"")])).unwrap();
        assert_eq!(names(&content), ["1.jpg"]);
        assert!(content.info.is_err());
    }

    #[test]
    fn metadata_that_unpacks_to_a_huge_file_is_rejected() {
        let huge = vec![b' '; usize::try_from(MAX_COMIC_INFO_BYTES).unwrap() + 1];
        let bytes = archive(&[("ComicInfo.xml", &huge), ("1.jpg", b"")]);
        assert!(bytes.len() < 100_000, "it is small on disk");
        assert!(matches!(
            read(&bytes).unwrap().info,
            Err(ComicInfoError::TooLarge)
        ));
    }

    #[test]
    fn a_page_is_unpacked_whole_or_not_at_all() {
        let image = b"image ".repeat(100);
        let stored = SimpleFileOptions::default().compression_method(CompressionMethod::Stored);
        for options in [SimpleFileOptions::default(), stored] {
            let bytes = archive_with(&[("2.jpg", b"two"), ("1.jpg", &image)], options);
            let print = fingerprint(&bytes).unwrap();
            let page = |entry, limit| read_page_up_to(Cursor::new(&bytes), &print, entry, limit);
            assert_eq!(page(1, 600).unwrap(), image);
            assert_eq!(page(0, 600).unwrap(), b"two");
            assert!(matches!(page(1, 599), Err(PageError::TooLarge)));
        }

        let mut bytes = archive_with(&[("1.jpg", &image)], stored);
        let print = fingerprint(&bytes).unwrap();
        let place = bytes.windows(6).position(|part| part == b"image ").unwrap();
        bytes[place] = b'X';
        let damaged = read_page(Cursor::new(&bytes), &print, 0);
        assert!(matches!(damaged, Err(PageError::Damaged(_))));

        let other = archive(&[("1.jpg", b"other")]);
        for changed in [&other[..], &bytes[..bytes.len() - 30], b""] {
            let page = read_page(Cursor::new(changed), &print, 0);
            assert!(matches!(page, Err(PageError::Changed)));
        }
    }

    /// An archive behind 5 GiB of zeros, which take no memory.
    #[derive(Default)]
    struct Large {
        archive: Cursor<Vec<u8>>,
        /// The place in the zeros, or their size when it is in the archive.
        zeros: u64,
    }

    const ZEROS: u64 = 5 * 1024 * 1024 * 1024;

    impl Read for Large {
        fn read(&mut self, buffer: &mut [u8]) -> io::Result<usize> {
            if self.zeros == ZEROS {
                return self.archive.read(buffer);
            }
            let read = io::repeat(0).take(ZEROS - self.zeros).read(buffer)?;
            self.zeros += read as u64;
            Ok(read)
        }
    }

    impl Write for Large {
        fn write(&mut self, bytes: &[u8]) -> io::Result<usize> {
            assert_eq!(self.zeros, ZEROS, "nothing is written over the zeros");
            self.archive.write(bytes)
        }

        fn flush(&mut self) -> io::Result<()> {
            Ok(())
        }
    }

    impl Seek for Large {
        fn seek(&mut self, to: SeekFrom) -> io::Result<u64> {
            let to = match to {
                SeekFrom::Start(to) => Some(to),
                SeekFrom::End(by) => {
                    (ZEROS + self.archive.get_ref().len() as u64).checked_add_signed(by)
                }
                SeekFrom::Current(by) => {
                    (self.zeros + self.archive.position()).checked_add_signed(by)
                }
            };
            let to = to.ok_or(io::ErrorKind::InvalidInput)?;
            self.zeros = to.min(ZEROS);
            self.archive.set_position(to - self.zeros);
            Ok(to)
        }
    }

    #[test]
    fn pages_behind_the_first_4_gib_are_read() {
        let empty = Large {
            zeros: ZEROS,
            ..Large::default()
        };
        let mut writer = ZipWriter::new(empty);
        for (name, content) in [("1.jpg", "one"), ("2.jpg", "two")] {
            writer
                .start_file(name, SimpleFileOptions::default())
                .unwrap();
            writer.write_all(content.as_bytes()).unwrap();
        }
        let bytes = writer.finish().unwrap().archive.into_inner();
        let has_zip64_end = bytes.windows(4).any(|part| part == b"PK\x06\x06");
        assert!(has_zip64_end, "the places have to need 64 bits");

        let open = || Large {
            archive: Cursor::new(bytes.clone()),
            ..Large::default()
        };
        let comic = read_cbz(open());
        assert_eq!(names(&comic.content.unwrap()), ["1.jpg", "2.jpg"]);
        let last = read_page(open(), &comic.fingerprint.unwrap(), 1).unwrap();
        assert_eq!(last, b"two");
    }

    #[test]
    fn the_fingerprint_changes_with_any_file_in_the_archive() {
        let files: [(&str, &[u8]); 2] = [("1.jpg", b"image"), ("ComicInfo.xml", b"<ComicInfo/>")];
        let original = fingerprint(&archive(&files)).unwrap();
        let stored = SimpleFileOptions::default().compression_method(CompressionMethod::Stored);

        assert!(original.starts_with("zip1:"));
        assert_eq!(
            fingerprint(&archive_with(&files, stored)).unwrap(),
            original
        );
        for changed in [
            [("1.jpg", &b"other"[..]), files[1]],
            [("2.jpg", b"image"), files[1]],
            [files[0], ("ComicInfo.xml", b"<ComicInfo />")],
            [files[1], files[0]],
        ] {
            assert_ne!(fingerprint(&archive(&changed)).unwrap(), original);
        }
        assert_ne!(fingerprint(&archive(&files[..1])).unwrap(), original);
    }

    #[test]
    fn only_a_readable_list_has_a_fingerprint() {
        let no_pages = archive(&[("a.txt", b"")]);
        assert!(fingerprint(&no_pages).is_some());
        assert!(fingerprint(&no_pages[..no_pages.len() - 30]).is_none());
    }

    #[test]
    fn unusable_archives_are_told_apart() {
        let good = archive(&[("1.jpg", b"image")]);
        assert!(matches!(read(b""), Err(CbzError::Damaged(_))));
        assert!(matches!(read(b"not a zip"), Err(CbzError::Damaged(_))));
        assert!(matches!(
            read(&good[..good.len() - 30]),
            Err(CbzError::Damaged(_))
        ));
        assert!(matches!(
            read(&archive(&[("a.txt", b"")])),
            Err(CbzError::NoPages)
        ));
        let password = SimpleFileOptions::default()
            .with_deprecated_encryption(b"secret")
            .unwrap();
        assert!(matches!(
            read(&archive_with(&[("1.jpg", b"image")], password)),
            Err(CbzError::Encrypted)
        ));
    }

    #[test]
    fn a_failing_disk_is_not_a_damaged_archive() {
        struct BadDisk;
        impl Read for BadDisk {
            fn read(&mut self, _: &mut [u8]) -> io::Result<usize> {
                Err(io::Error::from_raw_os_error(5))
            }
        }
        impl Seek for BadDisk {
            fn seek(&mut self, _: io::SeekFrom) -> io::Result<u64> {
                Ok(1_000)
            }
        }
        assert!(matches!(read_cbz(BadDisk).content, Err(CbzError::Io(_))));
    }

    #[test]
    fn a_disk_that_fails_at_the_metadata_is_not_broken_metadata() {
        /// Fails when the start of the file is read, where the metadata is.
        struct BadStart(Cursor<Vec<u8>>);
        impl Read for BadStart {
            fn read(&mut self, buffer: &mut [u8]) -> io::Result<usize> {
                if self.0.position() < 40 {
                    return Err(io::Error::from_raw_os_error(5));
                }
                self.0.read(buffer)
            }
        }
        impl Seek for BadStart {
            fn seek(&mut self, position: io::SeekFrom) -> io::Result<u64> {
                self.0.seek(position)
            }
        }
        let pages: Vec<_> = (0..2_000).map(|page| format!("{page}.jpg")).collect();
        let mut files: Vec<(&str, &[u8])> = vec![("ComicInfo.xml", b"<ComicInfo/>")];
        files.extend(pages.iter().map(|name| (name.as_str(), &b""[..])));
        let bytes = archive(&files);

        assert!(read(&bytes).unwrap().info.is_ok());
        let result = read_cbz(BadStart(Cursor::new(bytes))).content;
        assert!(matches!(result, Err(CbzError::Io(_))), "{result:?}");
    }

    #[test]
    fn too_many_files_are_rejected() {
        let bytes = archive(&[("1.jpg", b""), ("2.jpg", b""), ("3.jpg", b"")]);
        let read = |limit| {
            let mut archive = ZipArchive::new(Cursor::new(&bytes)).unwrap();
            read_content(&mut archive, limit)
        };
        assert!(read(3).is_ok());
        assert!(matches!(read(2), Err(CbzError::TooManyEntries)));
    }

    proptest! {
        #[test]
        fn any_bytes_are_read_without_a_panic(bytes: Vec<u8>) {
            let _ = read(&bytes);
        }

        #[test]
        fn a_damaged_archive_is_read_without_a_panic(
            changes in prop::collection::vec((any::<prop::sample::Index>(), any::<u8>()), 1..8)
        ) {
            let mut bytes = archive(&[
                ("ComicInfo.xml", b"<ComicInfo><Title>A</Title></ComicInfo>"),
                ("1.jpg", b"image"),
            ]);
            for (place, value) in changes {
                let place = place.index(bytes.len());
                bytes[place] = value;
            }
            let _ = read(&bytes);
        }
    }
}
