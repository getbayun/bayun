// SPDX-License-Identifier: AGPL-3.0-only

//! Thumbnails of covers (ADR-0074) and of pages (ADR-0093), and pages as JPEG (ADR-0095).
//! A small file can unpack to a huge image, so the memory is worked out from the header
//! before anything is unpacked.

use std::{error::Error, io::Cursor};

use image::{
    ColorType, DynamicImage, GenericImageView, ImageDecoder, ImageError, ImageFormat, ImageReader,
    Limits, RgbImage, RgbaImage, codecs::jpeg::JpegEncoder, error::LimitErrorKind, imageops,
};
use jxl::api::{
    Event, JxlColorType, JxlDataFormat, JxlDecoder, JxlDecoderOptions, JxlOutputBuffer,
    JxlPixelFormat,
};
use zune_jpeg::{
    JpegDecoder, JpegScale,
    zune_core::{bytestream::ZCursor, colorspace::ColorSpace, options::DecoderOptions},
};

/// The version of the rules here. It has to grow with every change of the sizes, the
/// quality or the way covers are cut, so that old thumbnails are made again.
pub const THUMBNAIL_RULES: u32 = 2;

/// The largest width and height.
const SMALL: (u32, u32) = (240, 360);
const LARGE: (u32, u32) = (480, 720);
const QUALITY: u8 = 80;

/// For a page that people read.
const PAGE_QUALITY: u8 = 90;
const FILTER: imageops::FilterType = imageops::FilterType::Lanczos3;

const LIMITS: MemoryLimits = MemoryLimits {
    pixels: 40_000_000,
    shrunk_pixels: 100_000_000,
    bytes: 256 * 1024 * 1024,
};

/// How a JPEG can be unpacked at a smaller size, the smallest first.
const JPEG_SCALES: [JpegScale; 7] = [
    JpegScale::Eighth,
    JpegScale::Quarter,
    JpegScale::ThreeEighths,
    JpegScale::Half,
    JpegScale::FiveEighths,
    JpegScale::ThreeQuarters,
    JpegScale::SevenEighths,
];

/// How a JPEG XL file starts: alone and in a container.
const JXL_SIGNATURES: [&[u8]; 2] = [b"\xff\x0a", b"\0\0\0\x0cJXL \r\n\x87\n"];

/// How many bytes a pixel of a JPEG XL takes next to the finished one, as measured.
const JXL_EXTRA: u64 = 2;

/// How much one image may take.
#[derive(Clone, Copy)]
struct MemoryLimits {
    pixels: u64,
    /// For a JPEG that is unpacked at a smaller size. It only guards the time.
    shrunk_pixels: u64,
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
    let front = |dimensions| {
        let (width, height) = top(dimensions);
        if width > height && front_is_left {
            (width.div_ceil(2), height)
        } else {
            (width, height)
        }
    };
    let image = unpack_for(file, limits, front, LARGE)?;
    let front = front(image.dimensions());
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
    let image = unpack_for(file, LIMITS, top, SMALL)?;
    let part = top(image.dimensions());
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
fn top((width, height): (u32, u32)) -> (u32, u32) {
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
        if pixels > self.pixels {
            return Err(ThumbnailError::TooLarge);
        }
        // Some decoders keep a copy of the file.
        let unpacking = pixels
            .saturating_mul(extra)
            .saturating_add(file.len() as u64);
        self.check_bytes(file, (width, height), output, unpacking)
    }

    /// `unpacking` is how many bytes there are in the meantime, next to the pixels.
    fn check_bytes(
        self,
        file: &[u8],
        (width, height): (u32, u32),
        output: u64,
        unpacking: u64,
    ) -> Result<(), ThumbnailError> {
        // Making it smaller first gives rows of the old width with 4 numbers of 4 bytes.
        let resizing = u64::from(width) * u64::from(height.min(LARGE.1)) * 16;
        let bytes = (file.len() as u64)
            .saturating_add(output)
            .saturating_add(unpacking.max(resizing));
        if bytes > self.bytes {
            return Err(ThumbnailError::TooLarge);
        }
        Ok(())
    }
}

/// Unpacks an image whose `part` will be made to fit in a box, without transparency. A JPEG
/// can come out smaller, but still twice as large as needed.
fn unpack_for(
    file: &[u8],
    limits: MemoryLimits,
    part: impl Fn((u32, u32)) -> (u32, u32),
    within: (u32, u32),
) -> Result<DynamicImage, ThumbnailError> {
    let shrunk = unpack_shrunk_jpeg(file, limits, |dimensions| {
        let old = part(dimensions);
        let new = fit(old, within);
        JPEG_SCALES.into_iter().find(|scale| {
            let is_enough = |old: u32, new: u32| {
                old as usize * scale.numerator() >= 2 * new as usize * scale.denominator()
            };
            is_enough(old.0, new.0) && is_enough(old.1, new.1)
        })
    })?;
    match shrunk {
        Some(image) => Ok(image),
        None => Ok(on_white(unpack(file, limits)?)),
    }
}

/// Unpacks a JPEG at a smaller size (ADR-0096). Nothing when it isn't a JPEG, the size is
/// already right or the decoder can't do it, and then `unpack` has to try.
fn unpack_shrunk_jpeg(
    file: &[u8],
    limits: MemoryLimits,
    choose: impl Fn((u32, u32)) -> Option<JpegScale>,
) -> Result<Option<DynamicImage>, ThumbnailError> {
    if !matches!(image::guess_format(file), Ok(ImageFormat::Jpeg)) {
        return Ok(None);
    }
    let options = DecoderOptions::default()
        .set_max_width(usize::MAX)
        .set_max_height(usize::MAX)
        .jpeg_set_out_colorspace(ColorSpace::RGB);
    let mut decoder = JpegDecoder::new_with_options(ZCursor::new(file), options);
    if decoder.decode_headers().is_err() {
        return Ok(None);
    }
    let side = |side: usize| u32::try_from(side).map_err(|_| ThumbnailError::TooLarge);
    let Some((width, height)) = decoder.dimensions() else {
        return Ok(None);
    };
    let dimensions = (side(width)?, side(height)?);
    let Some(scale) = choose(dimensions) else {
        return Ok(None);
    };
    let (Some((width, height)), Some(output)) = (
        decoder.scaled_dimensions(scale),
        decoder.scaled_output_buffer_size(scale),
    ) else {
        return Ok(None);
    };
    let new = (side(width)?, side(height)?);

    let pixels = u64::from(dimensions.0) * u64::from(dimensions.1);
    // The decoder keeps the smaller image apart from what it gives.
    let unpacking = kept_by_progressive_jpeg(file, pixels).saturating_add(output as u64);
    if pixels > limits.shrunk_pixels {
        return Err(ThumbnailError::TooLarge);
    }
    limits.check_bytes(file, new, output as u64, unpacking)?;
    let mut image = vec![0; output];
    match decoder.decode_scaled_into(scale, &mut image) {
        Ok(()) => Ok(RgbImage::from_raw(new.0, new.1, image).map(Into::into)),
        // The other way says what is wrong, or can do more.
        Err(_) => Ok(None),
    }
}

/// How many bytes a decoder keeps of a progressive JPEG, whatever the size of the result: 2
/// for each number of each colour, and 8 more for every 64 numbers to mark those that aren't
/// zero. Often there are fewer numbers of the colours than of the brightness.
fn kept_by_progressive_jpeg(file: &[u8], pixels: u64) -> u64 {
    let Some(frame) = progressive_frame(file) else {
        return 0;
    };
    // After the length, precision, height, width and count, 3 bytes for each colour. The
    // second one is how many blocks it has across and down.
    let colours = usize::from(frame.get(7).copied().unwrap_or(4));
    let (blocks, _) = frame.get(8..).unwrap_or_default().as_chunks::<3>();
    let blocks: Vec<_> = blocks
        .iter()
        .take(colours)
        .map(|colour| (u64::from(colour[1] >> 4), u64::from(colour[1] & 15)))
        .collect();
    let across = blocks.iter().map(|blocks| blocks.0).max().unwrap_or(1);
    let down = blocks.iter().map(|blocks| blocks.1).max().unwrap_or(1);
    let all: u64 = blocks.iter().map(|blocks| blocks.0 * blocks.1).sum();
    pixels
        .saturating_mul(17 * all)
        .div_ceil(8 * (across * down).max(1))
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
    progressive_frame(file).map_or(0, |frame| {
        let colours = frame.get(7).copied().unwrap_or(4);
        u64::from(colours) * 5 / 2
    })
}

/// What the header of a progressive JPEG says about the image, from its length on. Nothing
/// for other files.
fn progressive_frame(file: &[u8]) -> Option<&[u8]> {
    let mut rest = file.get(2..).unwrap_or_default();
    while let [0xff, marker, high, low, ..] = *rest {
        match marker {
            // Padding.
            0xff => {
                rest = &rest[1..];
                continue;
            }
            // The kinds of frames that come in passes.
            0xc2 | 0xc6 | 0xca | 0xce => return Some(&rest[2..]),
            // The image itself starts.
            0xda => break,
            _ => {}
        }
        let length = usize::from(u16::from_be_bytes([high, low]));
        rest = rest.get(2 + length..).unwrap_or_default();
    }
    None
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

    /// 1200 × 1800 pixels in passes, the same colours as in `picture`, with fewer numbers of
    /// the colours than of the brightness.
    const PROGRESSIVE: &[u8] = include_bytes!("../testdata/progressive.jpg");

    #[test]
    fn a_jpeg_comes_out_smaller_but_large_enough() {
        for ((width, height), within, expected) in [
            ((1200, 1800), SMALL, (600, 900)),
            ((1920, 2880), SMALL, (480, 720)),
            ((1928, 2880), SMALL, (482, 720)),
            ((1912, 2880), SMALL, (478, 720)),
            ((1200, 1800), LARGE, (1050, 1575)),
            ((2400, 1200), SMALL, (600, 300)),
            // Only the top of a strip counts.
            ((960, 4000), SMALL, (480, 2000)),
            // Already about right.
            ((500, 750), SMALL, (500, 750)),
            ((100, 100), SMALL, (100, 100)),
        ] {
            let file = jpeg_file(width, height);
            let made = unpack_for(&file, LIMITS, top, within).unwrap();
            assert_eq!(made.dimensions(), expected, "{width} × {height}");
        }
    }

    #[test]
    fn a_large_jpeg_needs_only_the_memory_of_a_small_one() {
        for file in [&jpeg_file(1200, 1800)[..], PROGRESSIVE] {
            let made = make_thumbnails(file, false).unwrap();
            for (made, expected) in [(made.large, LARGE), (made.small, SMALL)] {
                let made = image::load_from_memory(&made).unwrap().into_rgb8();
                assert_eq!(made.dimensions(), expected);
                assert!(is_near(*made.get_pixel(expected.0 / 2, 10), RED));
                let below = (expected.0 / 2, expected.1 - 10);
                assert!(is_near(*made.get_pixel(below.0, below.1), BLUE));
            }
        }

        // More pixels than for other images.
        let limits = MemoryLimits {
            pixels: 1,
            shrunk_pixels: 2_160_000,
            bytes: 18_100_000,
        };
        assert!(make_within(PROGRESSIVE, false, limits).is_ok());
        for limits in [
            MemoryLimits {
                shrunk_pixels: 2_159_999,
                ..limits
            },
            MemoryLimits {
                bytes: 17_000_000,
                ..limits
            },
        ] {
            let result = make_within(PROGRESSIVE, false, limits);
            assert!(matches!(result, Err(ThumbnailError::TooLarge)));
        }
    }

    #[test]
    fn a_jpeg_that_comes_in_passes_needs_more_memory() {
        // 2 and 1/8 bytes for the brightness and half of that for both colours.
        assert_eq!(kept_by_progressive_jpeg(PROGRESSIVE, 1000), 3188);
        let mut file = jpeg_file(100, 150);
        assert_eq!(kept_by_progressive_jpeg(&file, 1000), 0);
        assert_eq!(jpeg_extra(&file), 0);
        // The same image marked as progressive.
        let frame = file.windows(2).position(|marker| marker == [0xff, 0xc0]);
        file[frame.unwrap() + 1] = 0xc2;
        assert_eq!(jpeg_extra(&file), 7);
        for cut in 0..file.len().min(700) {
            let _ = kept_by_progressive_jpeg(&file[..cut], u64::MAX);
        }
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
            let limits = MemoryLimits {
                pixels,
                shrunk_pixels: 0,
                bytes,
            };
            make_within(&file, false, limits)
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
