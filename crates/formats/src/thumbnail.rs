// SPDX-License-Identifier: AGPL-3.0-only

//! Thumbnails of covers (ADR-0074) and of pages (ADR-0093), and pages as JPEG (ADR-0075).
//! A small file can unpack to a huge image, so the memory is worked out from the header
//! before anything is unpacked.

use std::{error::Error, io::Cursor};

use image::{
    ColorType, DynamicImage, GenericImageView, ImageDecoder, ImageError, ImageFormat, ImageReader,
    Limits, RgbaImage, codecs::jpeg::JpegEncoder, error::LimitErrorKind, imageops,
};
use jxl::api::{
    Event, JxlColorType, JxlDataFormat, JxlDecoder, JxlDecoderOptions, JxlOutputBuffer,
    JxlPixelFormat,
};

/// The version of the rules here. It has to grow with every change of the sizes, the
/// quality or the way covers are cut, so that old thumbnails are made again.
pub const THUMBNAIL_RULES: u32 = 1;

/// The largest width and height.
const SMALL: (u32, u32) = (240, 360);
const LARGE: (u32, u32) = (480, 720);
const QUALITY: u8 = 80;

/// For a page that people read.
const PAGE_QUALITY: u8 = 90;
const FILTER: imageops::FilterType = imageops::FilterType::Lanczos3;

const LIMITS: MemoryLimits = MemoryLimits {
    pixels: 40_000_000,
    bytes: 256 * 1024 * 1024,
};

/// How a JPEG XL file starts: alone and in a container.
const JXL_SIGNATURES: [&[u8]; 2] = [b"\xff\x0a", b"\0\0\0\x0cJXL \r\n\x87\n"];

/// How many bytes a pixel of a JPEG XL takes next to the finished one, as measured.
const JXL_EXTRA: u64 = 2;

/// How much one image may take.
#[derive(Clone, Copy)]
struct MemoryLimits {
    pixels: u64,
    bytes: u64,
}

/// A cover in both sizes, as JPEG.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Thumbnails {
    /// Fits in 240 × 360 pixels.
    pub small: Vec<u8>,
    /// Fits in 480 × 720 pixels.
    pub large: Vec<u8>,
}

/// Why a cover has no thumbnail.
#[derive(Debug, thiserror::Error)]
#[non_exhaustive]
pub enum ThumbnailError {
    /// It isn't an image or is in a format that the server can't unpack, such as AVIF.
    #[error("the format of the image isn't supported")]
    Unsupported,
    /// Unpacking it would take too much memory.
    #[error("the image is too large")]
    TooLarge,
    /// The image is damaged.
    #[error("the image is damaged")]
    Damaged(#[source] Box<dyn Error + Send + Sync>),
}

impl From<ImageError> for ThumbnailError {
    fn from(error: ImageError) -> Self {
        match error {
            ImageError::Limits(error) if error.kind() != LimitErrorKind::DimensionError => {
                Self::TooLarge
            }
            ImageError::Unsupported(_) => Self::Unsupported,
            error => Self::Damaged(error.into()),
        }
    }
}

impl From<jxl::error::Error> for ThumbnailError {
    fn from(error: jxl::error::Error) -> Self {
        match error {
            jxl::error::Error::ImageSizeTooLarge(..) => Self::TooLarge,
            error => Self::Damaged(error.into()),
        }
    }
}

/// The width and height of an image, from its header. Nothing when it can't be read.
#[must_use]
pub fn image_size(file: &[u8]) -> Option<(u32, u32)> {
    let size = imagesize::blob_size(file).ok()?;
    let width = u32::try_from(size.width).ok()?;
    let height = u32::try_from(size.height).ok()?;
    (width > 0 && height > 0).then_some((width, height))
}

/// Makes thumbnails of a cover. `front_is_left` says that in a wide image the front
/// cover is the left half.
///
/// # Errors
///
/// When the image can't be unpacked or would take too much memory.
pub fn make_thumbnails(file: &[u8], front_is_left: bool) -> Result<Thumbnails, ThumbnailError> {
    make_within(file, front_is_left, LIMITS)
}

fn make_within(
    file: &[u8],
    front_is_left: bool,
    limits: MemoryLimits,
) -> Result<Thumbnails, ThumbnailError> {
    let image = on_white(unpack(file, limits)?);
    let (width, height) = top(&image);
    let front = if width > height && front_is_left {
        (width.div_ceil(2), height)
    } else {
        (width, height)
    };
    let large = shrink(image, front, LARGE);
    let (new_width, new_height) = fit(front, SMALL);
    let small = large.resize_exact(new_width, new_height, FILTER);
    Ok(Thumbnails {
        small: jpeg(small)?,
        large: jpeg(large)?,
    })
}

/// Makes the small thumbnail of any page. A wide one stays whole.
///
/// # Errors
///
/// When the image can't be unpacked or would take too much memory.
pub fn make_page_thumbnail(file: &[u8]) -> Result<Vec<u8>, ThumbnailError> {
    let image = on_white(unpack(file, LIMITS)?);
    let part = top(&image);
    jpeg(shrink(image, part, SMALL))
}

/// Makes a JPEG as large as the page, for a client that can't show its format.
///
/// # Errors
///
/// When the image can't be unpacked or would take too much memory.
pub fn page_to_jpeg(file: &[u8]) -> Result<Vec<u8>, ThumbnailError> {
    // Not copied to another kind of pixels, because a whole page takes a lot of memory.
    let page = on_white(unpack(file, LIMITS)?).into_rgba8();
    let mut file = Vec::new();
    JpegEncoder::new_with_quality(&mut file, PAGE_QUALITY).encode_image(&page)?;
    Ok(file)
}

/// The dimensions of an image without what is too far down. A long strip would leave a
/// thumbnail a few pixels wide.
fn top(image: &DynamicImage) -> (u32, u32) {
    let (width, height) = image.dimensions();
    if u64::from(height) > 2 * u64::from(width) {
        (width, (width * 3).div_ceil(2))
    } else {
        (width, height)
    }
}

/// Makes the top left part of an image fit in a box.
fn shrink(image: DynamicImage, (width, height): (u32, u32), within: (u32, u32)) -> DynamicImage {
    let (new_width, new_height) = fit((width, height), within);
    match image {
        DynamicImage::ImageRgba8(image) => {
            let part = image.view(0, 0, width, height);
            imageops::resize(&*part, new_width, new_height, FILTER).into()
        }
        image => {
            let image = image.into_rgb8();
            let part = image.view(0, 0, width, height);
            imageops::resize(&*part, new_width, new_height, FILTER).into()
        }
    }
}

/// The dimensions in the same proportions that fit in a box. An image never grows.
fn fit((width, height): (u32, u32), (max_width, max_height): (u32, u32)) -> (u32, u32) {
    let scale = (f64::from(max_width) / f64::from(width))
        .min(f64::from(max_height) / f64::from(height))
        .min(1.0);
    #[expect(
        clippy::cast_possible_truncation,
        clippy::cast_sign_loss,
        reason = "between 0 and the old side"
    )]
    let side = |side: u32| ((f64::from(side) * scale).round() as u32).max(1);
    (side(width), side(height))
}

fn jpeg(image: DynamicImage) -> Result<Vec<u8>, ThumbnailError> {
    let mut file = Vec::new();
    JpegEncoder::new_with_quality(&mut file, QUALITY).encode_image(&image.into_rgb8())?;
    Ok(file)
}

/// Puts a transparent image on white, because JPEG has no transparency.
fn on_white(image: DynamicImage) -> DynamicImage {
    if !image.color().has_alpha() {
        return image;
    }
    let mut image = image.into_rgba8();
    for pixel in image.pixels_mut() {
        let alpha = u16::from(pixel[3]);
        for part in &mut pixel.0 {
            let mixed = (u16::from(*part) * alpha + 255 * (255 - alpha)) / 255;
            *part = u8::try_from(mixed).unwrap_or(u8::MAX);
        }
        pixel[3] = u8::MAX;
    }
    image.into()
}

impl MemoryLimits {
    /// Checks an image before it is unpacked. `output` is how many bytes the pixels take
    /// and `extra` how many more each of them needs in the meantime.
    fn check(
        self,
        file: &[u8],
        (width, height): (u32, u32),
        output: u64,
        extra: u64,
    ) -> Result<(), ThumbnailError> {
        let pixels = u64::from(width) * u64::from(height);
        // Making it smaller first gives rows of the old width with 4 numbers of 4 bytes.
        let resizing = u64::from(width) * u64::from(height.min(LARGE.1)) * 16;
        // Some decoders keep a copy of the file.
        let file = file.len() as u64;
        let unpacking = pixels.saturating_mul(extra).saturating_add(file);
        let bytes = file
            .saturating_add(output)
            .saturating_add(unpacking.max(resizing));
        if pixels > self.pixels || bytes > self.bytes {
            return Err(ThumbnailError::TooLarge);
        }
        Ok(())
    }
}

// shortcut: the rotation from EXIF and colour profiles are ignored, use them when covers
// turn up that lie on their side or have wrong colours
fn unpack(file: &[u8], limits: MemoryLimits) -> Result<DynamicImage, ThumbnailError> {
    if JXL_SIGNATURES.iter().any(|start| file.starts_with(start)) {
        return unpack_jxl(file, limits);
    }
    let format = image::guess_format(file).map_err(|_| ThumbnailError::Unsupported)?;
    let mut extra = match format {
        ImageFormat::Jpeg => jpeg_extra(file),
        ImageFormat::Png => 0,
        ImageFormat::Gif | ImageFormat::WebP => 4,
        _ => return Err(ThumbnailError::Unsupported),
    };
    // In case the header is false.
    let mut decoder_limits = Limits::default();
    decoder_limits.max_alloc = Some(limits.bytes);
    let mut reader = ImageReader::with_format(Cursor::new(file), format);
    reader.limits(decoder_limits);
    let decoder = reader.into_decoder()?;
    if !matches!(decoder.color_type(), ColorType::Rgb8 | ColorType::Rgba8) {
        // It is copied to one of these.
        extra = extra.max(4);
    }
    if format == ImageFormat::WebP && decoder.color_type().has_alpha() {
        // Measured: the transparency is unpacked apart from the colours.
        extra = 7;
    }
    limits.check(file, decoder.dimensions(), decoder.total_bytes(), extra)?;
    Ok(DynamicImage::from_decoder(decoder)?)
}

/// How many bytes a pixel of a JPEG takes next to the finished one. A progressive file
/// comes in many passes over the whole image, so the decoder keeps all of it as numbers
/// of 2 bytes, and it ignores its own limit of memory.
fn jpeg_extra(file: &[u8]) -> u64 {
    let mut rest = file.get(2..).unwrap_or_default();
    while let [0xff, marker, high, low, ..] = *rest {
        match marker {
            // Padding.
            0xff => {
                rest = &rest[1..];
                continue;
            }
            // The kinds of frames that come in passes. The number of colours is after
            // the length, precision, height and width.
            0xc2 | 0xc6 | 0xca | 0xce => {
                let colours = rest.get(9).copied().unwrap_or(4);
                return u64::from(colours) * 5 / 2;
            }
            // The image itself starts.
            0xda => break,
            _ => {}
        }
        let length = usize::from(u16::from_be_bytes([high, low]));
        rest = rest.get(2 + length..).unwrap_or_default();
    }
    0
}

fn unpack_jxl(file: &[u8], limits: MemoryLimits) -> Result<DynamicImage, ThumbnailError> {
    let cut = || ThumbnailError::Damaged("the file ends too early".into());
    let mut options = JxlDecoderOptions::default();
    // It also stops frames that are larger than the image. A pixel has 4 samples.
    options.sample_limit = usize::try_from(limits.pixels * 4).ok();
    let mut decoder = JxlDecoder::new(options);
    let mut input = file;
    if decoder.process(&mut input, None, None)? != Event::BasicInfo {
        return Err(cut());
    }
    let info = decoder.basic_info().ok_or_else(cut)?;
    let (width, height) = info.size;
    let more_channels = info.extra_channels.len();
    let dimensions = u32::try_from(width).ok().zip(u32::try_from(height).ok());
    let dimensions = dimensions.ok_or(ThumbnailError::TooLarge)?;
    let output = 4 * u64::from(dimensions.0) * u64::from(dimensions.1);
    let extra = JXL_EXTRA + 4 * more_channels as u64;
    limits.check(file, dimensions, output, extra)?;

    decoder.set_pixel_format(JxlPixelFormat {
        color_type: JxlColorType::Rgba,
        color_data_format: Some(JxlDataFormat::U8 { bit_depth: 8 }),
        extra_channel_format: vec![None; more_channels],
    })?;
    let mut image = RgbaImage::new(dimensions.0, dimensions.1);
    let mut output = JxlOutputBuffer::new(&mut image, height, 4 * width);
    loop {
        let output = Some(std::slice::from_mut(&mut output));
        match decoder.process(&mut input, output, None)? {
            Event::FrameHeader => {}
            Event::FrameComplete { .. } => return Ok(image.into()),
            _ => return Err(cut()),
        }
    }
}

#[cfg(test)]
mod tests {
    use image::{
        ImageEncoder, Rgb, RgbImage, Rgba,
        codecs::{png::PngEncoder, webp::WebPEncoder},
    };

    use super::*;

    const RED: Rgb<u8> = Rgb([200, 0, 0]);
    const BLUE: Rgb<u8> = Rgb([0, 0, 200]);

    /// Red with one half in blue: the bottom or the right one.
    fn picture(width: u32, height: u32) -> RgbImage {
        RgbImage::from_fn(width, height, |x, y| {
            let is_blue = if width > height {
                x >= width / 2
            } else {
                y >= height / 2
            };
            if is_blue { BLUE } else { RED }
        })
    }

    fn png(image: &[u8], width: u32, height: u32, color: ColorType) -> Vec<u8> {
        let mut file = Vec::new();
        let encoder = PngEncoder::new(&mut file);
        encoder
            .write_image(image, width, height, color.into())
            .unwrap();
        file
    }

    fn jpeg_file(width: u32, height: u32) -> Vec<u8> {
        let mut file = Vec::new();
        let mut encoder = JpegEncoder::new(&mut file);
        encoder.encode_image(&picture(width, height)).unwrap();
        file
    }

    fn thumbnail(width: u32, height: u32, front_is_left: bool) -> RgbImage {
        let file = png(&picture(width, height), width, height, ColorType::Rgb8);
        let made = make_thumbnails(&file, front_is_left).unwrap();
        let small = image::load_from_memory(&made.small).unwrap();
        assert!(small.width() <= SMALL.0 && small.height() <= SMALL.1);
        image::load_from_memory(&made.large).unwrap().into_rgb8()
    }

    fn is_near(pixel: Rgb<u8>, color: Rgb<u8>) -> bool {
        let mut parts = pixel.0.iter().zip(color.0);
        parts.all(|(part, wanted)| part.abs_diff(wanted) < 12)
    }

    #[test]
    fn a_thumbnail_keeps_the_proportions_and_never_grows() {
        for (cover, expected) in [
            ((960, 1440), (480, 720)),
            ((1000, 1000), (480, 480)),
            ((2000, 1000), (480, 240)),
            ((1000, 1900), (379, 720)),
            ((100, 150), (100, 150)),
            ((1, 1), (1, 1)),
        ] {
            let made = thumbnail(cover.0, cover.1, false).dimensions();
            assert_eq!(made, expected, "{cover:?}");
        }
    }

    #[test]
    fn the_front_is_cut_out_of_unusual_covers() {
        let strip = thumbnail(80, 1000, false);
        assert_eq!(strip.dimensions(), (80, 120));
        assert!(strip.pixels().all(|pixel| is_near(*pixel, RED)), "the top");

        let left = thumbnail(1200, 900, true);
        assert_eq!(left.dimensions(), (480, 720));
        assert!(is_near(*left.get_pixel(400, 700), RED));
        let whole = thumbnail(1200, 900, false);
        assert_eq!(whole.dimensions(), (480, 360));
        assert!(is_near(*whole.get_pixel(470, 100), BLUE));
        assert_eq!(thumbnail(900, 1200, true).dimensions(), (480, 640));
    }

    #[test]
    fn a_page_is_whole_unless_it_is_a_strip() {
        for (page, expected) in [
            ((960, 1440), (240, 360)),
            ((1200, 900), (240, 180)),
            ((80, 1000), (80, 120)),
        ] {
            let file = png(&picture(page.0, page.1), page.0, page.1, ColorType::Rgb8);
            let made = make_page_thumbnail(&file).unwrap();
            let made = image::load_from_memory(&made).unwrap();
            assert_eq!(made.dimensions(), expected, "{page:?}");
        }
    }

    #[test]
    fn a_page_in_jpeg_xl_becomes_a_jpeg_of_the_same_size() {
        let page = page_to_jpeg(JXL).unwrap();
        assert_eq!(image::guess_format(&page).unwrap(), ImageFormat::Jpeg);
        let page = image::load_from_memory(&page).unwrap();
        assert_eq!(Some(page.dimensions()), image_size(JXL));
        assert!(page_to_jpeg(&JXL[..JXL.len() / 2]).is_err());
    }

    #[test]
    fn transparent_parts_are_white() {
        let image = RgbaImage::from_pixel(50, 50, Rgba([0, 0, 0, 0]));
        let made = make_thumbnails(&png(&image, 50, 50, ColorType::Rgba8), false).unwrap();
        let made = image::load_from_memory(&made.large).unwrap().into_rgb8();
        assert!(is_near(*made.get_pixel(25, 25), Rgb([255, 255, 255])));
    }

    #[test]
    fn a_false_header_is_stopped_before_unpacking() {
        let mut huge_png = png(&picture(10, 10), 10, 10, ColorType::Rgb8);
        huge_png[16..24].copy_from_slice(&[0, 1, 0, 0, 0, 1, 0, 0]);
        let sum = png_checksum(&huge_png[12..29]);
        huge_png[29..33].copy_from_slice(&sum.to_be_bytes());

        let mut huge_jpeg = jpeg_file(10, 10);
        let frame = huge_jpeg
            .windows(2)
            .position(|marker| marker == [0xff, 0xc0]);
        let size = frame.unwrap() + 5;
        huge_jpeg[size..size + 4].copy_from_slice(&[0xea, 0x60, 0xea, 0x60]);

        // Not a small image, then each side as 2 bits that announce 30 more, then
        // default metadata. Sides are saved without 1.
        let ten_thousand = 0b11 | (9_999_u128 << 2);
        let header = (ten_thousand << 1) | (ten_thousand << (1 + 32 + 3)) | (0b11 << 68);
        let mut huge_jxl = JXL_SIGNATURES[0].to_vec();
        huge_jxl.extend(header.to_le_bytes());
        huge_jxl.extend([0; 64]);

        for (name, file) in [("png", huge_png), ("jpeg", huge_jpeg), ("jxl", huge_jxl)] {
            let result = make_thumbnails(&file, false);
            assert!(
                matches!(result, Err(ThumbnailError::TooLarge)),
                "{name}: {result:?}"
            );
        }
    }

    fn png_checksum(bytes: &[u8]) -> u32 {
        let next = |sum: u32, byte: &u8| {
            (0..8).fold(sum ^ u32::from(*byte), |sum, _| {
                (sum >> 1) ^ (0xedb8_8320 & (sum & 1).wrapping_neg())
            })
        };
        !bytes.iter().fold(u32::MAX, next)
    }

    #[test]
    fn an_image_that_comes_in_passes_needs_more_memory() {
        let mut file = jpeg_file(1000, 1900);
        let limits = MemoryLimits {
            pixels: 1_900_000,
            bytes: 18_000_000,
        };
        assert!(make_within(&file, false, limits).is_ok());
        let fewer_pixels = MemoryLimits {
            pixels: 1_899_999,
            ..limits
        };
        let result = make_within(&file, false, fewer_pixels);
        assert!(matches!(result, Err(ThumbnailError::TooLarge)));

        // The same image marked as progressive.
        let frame = file.windows(2).position(|marker| marker == [0xff, 0xc0]);
        file[frame.unwrap() + 1] = 0xc2;
        let result = make_within(&file, false, limits);
        assert!(matches!(result, Err(ThumbnailError::TooLarge)));
    }

    #[test]
    fn a_transparent_webp_needs_more_memory() {
        let mut file = Vec::new();
        let encoder = WebPEncoder::new_lossless(&mut file);
        let image = vec![200; 1000 * 1500 * 4];
        let color = ColorType::Rgba8.into();
        encoder.write_image(&image, 1000, 1500, color).unwrap();
        let within = |bytes| {
            let pixels = 1_500_000;
            make_within(&file, false, MemoryLimits { pixels, bytes })
        };
        // 11 bytes a pixel.
        assert!(matches!(within(16_000_000), Err(ThumbnailError::TooLarge)));
        assert!(within(19_000_000).is_ok());
    }

    #[test]
    fn damaged_and_unknown_files_are_told_apart() {
        for file in [&b""[..], b"text", b"\0\0\0\x20ftypavif\0\0\0\0"] {
            let result = make_thumbnails(file, false);
            assert!(
                matches!(result, Err(ThumbnailError::Unsupported)),
                "{result:?}"
            );
        }
        let whole = png(&picture(90, 90), 90, 90, ColorType::Rgb8);
        for file in [&whole[..60], JXL_SIGNATURES[0], &JXL[..JXL.len() / 2]] {
            let result = make_thumbnails(file, false);
            assert!(
                matches!(result, Err(ThumbnailError::Damaged(_))),
                "{result:?}"
            );
        }
    }

    #[test]
    fn a_jpeg_xl_cover_works() {
        let plain = make_thumbnails(JXL, false).unwrap();
        let made = image::load_from_memory(&plain.large).unwrap().into_rgb8();
        assert_eq!(made.dimensions(), (40, 60));
        assert!(is_near(*made.get_pixel(20, 10), RED));
        assert!(is_near(*made.get_pixel(20, 50), BLUE));
        assert_eq!(image_size(JXL), Some((40, 60)));

        // The same image in a container, also in parts.
        let start = b"\0\0\0\x0cJXL \r\n\x87\n\0\0\0\x14ftypjxl \0\0\0\0jxl ";
        for (name, number) in [(b"jxlc", &b""[..]), (b"jxlp", &[0x80, 0, 0, 0])] {
            let length = u32::try_from(8 + number.len() + JXL.len()).unwrap();
            let parts: [&[u8]; 5] = [start, &length.to_be_bytes(), name, number, JXL];
            let file = parts.concat();
            assert_eq!(make_thumbnails(&file, false).unwrap().large, plain.large);
            assert_eq!(image_size(&file), Some((40, 60)));
        }
    }

    /// 40 × 60 pixels, the same colours as in `picture`.
    const JXL: &[u8] = &[
        0xff, 0x0a, 0xd8, 0x01, 0x4e, 0x80, 0x48, 0x08, 0x04, 0x01, 0x00, 0x74, 0x00, 0x4b, 0x18,
        0x8b, 0x15, 0x00, 0xd4, 0x19, 0x3f, 0xc6, 0xa0, 0xbc, 0x40, 0x08, 0x00, 0x85, 0x04, 0x29,
        0x0d, 0x90, 0x85, 0x34, 0x8f, 0x6f, 0x5e, 0x64, 0x90, 0x0e, 0x68, 0x00,
    ];
}
