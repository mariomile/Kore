//! Card thumbnails for the `kore-asset://` protocol: a note card shows a
//! photo a few hundred points wide, and decoding the 12-megapixel original
//! for it costs tens of megabytes of memory per card and stalls scrolling.
//! A request carrying `kore-thumb` gets a JPEG no longer than
//! [`THUMBNAIL_LONG_EDGE`] on either side instead, made once and kept in the
//! app's cache directory (per device, outside the vault: nothing to sync and
//! nothing Obsidian or an agent would see). The cache key folds in the
//! file's path, size and modification time, so an edited image gets a fresh
//! thumbnail and a stale one is simply never asked for again.
//!
//! The note editor asks for `kore-inline` for larger JPEG previews.
//! A PDF's page asked with `kore-pdf-page=N` is cached the same way, larger:
//! its screen on iPhone reads the document as these pictures.

use std::path::{Path, PathBuf};

use super::asset_identity::sha256_hex;

/// Long edge of a card thumbnail, in pixels: a card at most ~420 points wide
/// on a 2x screen, with room for a portrait crop.
pub(super) const THUMBNAIL_LONG_EDGE: u32 = 960;

/// A 42rem note column on a 2x display, with some room for zoom.
const INLINE_LONG_EDGE: u32 = 1600;

/// Long edge of a PDF page read on its own screen, in pixels: a phone's full
/// width at 3x, so text stays crisp.
pub(super) const PDF_PAGE_LONG_EDGE: u32 = 1800;

/// Which picture of a file the protocol serves instead of the file.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(super) enum Picture {
    /// A card's thumbnail: a raster image shrunk, a PDF's first page.
    Card,
    /// A photo inside a note, with the original kept for the lightbox.
    Inline,
    /// One page of a PDF (from 1), at reading size.
    PdfPage(usize),
}

impl Picture {
    /// What tells this picture's cache file apart from the file's others.
    fn cache_variant(self) -> String {
        match self {
            Self::Card => THUMBNAIL_LONG_EDGE.to_string(),
            Self::Inline => format!("inline {INLINE_LONG_EDGE}"),
            Self::PdfPage(number) => format!("page {number} {PDF_PAGE_LONG_EDGE}"),
        }
    }
}

/// The cache file for one picture of one version of one file, or None when
/// the file can't be stat'ed (the caller then serves the original, which
/// reports the error).
pub(super) fn cache_path(cache_dir: &Path, image: &Path, picture: Picture) -> Option<PathBuf> {
    let meta = std::fs::metadata(image).ok()?;
    let modified = meta
        .modified()
        .ok()?
        .duration_since(std::time::UNIX_EPOCH)
        .ok()?
        .as_nanos();
    let key = format!(
        "{}\n{}\n{modified}\n{}",
        image.to_string_lossy(),
        meta.len(),
        picture.cache_variant()
    );
    Some(cache_dir.join(format!("{}.jpg", &sha256_hex(key.as_bytes())[..32])))
}

/// A fresh `picture` of `original` (of type `mime`), written to `cache_file`
/// for next time (the caller reads a cache hit itself, before reading the
/// original). A card shrinks a raster image and shows a PDF's first page; a
/// PDF page is only ever a PDF's. None for anything else, or when the
/// original doesn't decode (a WebP or GIF without a decoder here, a locked
/// PDF, a page it doesn't have): the caller decides what to serve instead.
pub(super) fn render(
    cache_file: &Path,
    mime: &str,
    original: &[u8],
    picture: Picture,
) -> Option<Vec<u8>> {
    let pdf_page = |number, long_edge| {
        let page = super::pdf_page::page(original, number, long_edge)?;
        crate::raster::encode_jpeg(&image::DynamicImage::ImageRgb8(page)).ok()
    };
    let jpeg = match (picture, mime == "application/pdf") {
        (Picture::Card, true) => pdf_page(1, THUMBNAIL_LONG_EDGE)?,
        (Picture::Card, false) => {
            crate::raster::downscale_jpeg(original, THUMBNAIL_LONG_EDGE).ok()?
        }
        (Picture::Inline, _) if mime == "image/jpeg" => inline_jpeg(original)?,
        (Picture::Inline, _) => return None,
        (Picture::PdfPage(number), true) => pdf_page(number, PDF_PAGE_LONG_EDGE)?,
        (Picture::PdfPage(_), false) => return None,
    };
    if let Some(dir) = cache_file.parent() {
        // A failed write only costs the next request a fresh thumbnail. Each
        // writer stages its own file: two cards asking for the same picture at
        // once must not interleave into one half-written JPEG.
        let staged = cache_file.with_extension(format!("{}.tmp", next_stage_id()));
        let written = std::fs::create_dir_all(dir)
            .and_then(|()| std::fs::write(&staged, &jpeg))
            .and_then(|()| std::fs::rename(&staged, cache_file));
        if let Err(err) = written {
            tracing::debug!(%err, "thumbnail cache write failed");
            let _ = std::fs::remove_file(&staged);
        }
    }
    Some(jpeg)
}

/// Read only the headers until we know a smaller JPEG is useful. Apply
/// EXIF after shrinking so a phone photo rotates at preview size.
fn inline_jpeg(original: &[u8]) -> Option<Vec<u8>> {
    use image::ImageDecoder;

    let mut decoder = image::codecs::jpeg::JpegDecoder::new(std::io::Cursor::new(original)).ok()?;
    let (width, height) = decoder.dimensions();
    if width.max(height) <= INLINE_LONG_EDGE
        || width.max(height) > crate::raster::MAX_DIMENSION
        || decoder.total_bytes() > crate::raster::MAX_ALLOC
    {
        return None;
    }
    let orientation = decoder.orientation().ok()?;
    // EXIF 5–8 swap the axes. Keep panoramas at their natural size if
    // shrinking would put them below Meowdown's 500px display-height cap
    // and change the layout of a full-width note.
    let (w, h) = if orientation.to_exif() >= 5 {
        (height, width)
    } else {
        (width, height)
    };
    if h * INLINE_LONG_EDGE < w * 500 {
        return None;
    }
    let mut preview = image::DynamicImage::from_decoder(decoder)
        .ok()?
        .thumbnail(INLINE_LONG_EDGE, INLINE_LONG_EDGE);
    preview.apply_orientation(orientation);
    crate::raster::encode_jpeg(&preview).ok()
}

/// A process-unique suffix for a staging file.
fn next_stage_id() -> String {
    static NEXT: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
    let id = NEXT.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
    format!("{}-{id}", std::process::id())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn png(width: u32, height: u32) -> Vec<u8> {
        let mut bytes = Vec::new();
        image::DynamicImage::new_rgb8(width, height)
            .write_to(
                &mut std::io::Cursor::new(&mut bytes),
                image::ImageFormat::Png,
            )
            .unwrap();
        bytes
    }

    #[test]
    fn shrinks_the_long_edge_and_keeps_the_result() {
        let dir = tempfile::tempdir().unwrap();
        let image = dir.path().join("photo.png");
        std::fs::write(&image, png(3000, 2000)).unwrap();
        let cache_file = cache_path(&dir.path().join("cache"), &image, Picture::Card).unwrap();

        let jpeg = render(
            &cache_file,
            "image/png",
            &std::fs::read(&image).unwrap(),
            Picture::Card,
        )
        .unwrap();
        let decoded = image::load_from_memory(&jpeg).unwrap();
        assert_eq!((decoded.width(), decoded.height()), (960, 640));
        assert_eq!(std::fs::read(&cache_file).unwrap(), jpeg);
    }

    #[test]
    fn inline_photos_keep_their_orientation_and_only_large_jpegs_are_reencoded() {
        use image::ImageEncoder;

        let dir = tempfile::tempdir().unwrap();
        let mut bytes = Vec::new();
        let mut encoder = image::codecs::jpeg::JpegEncoder::new(&mut bytes);
        // Little-endian TIFF with a single orientation tag (6 = rotate 90°).
        encoder
            .set_exif_metadata(
                b"II*\0\x08\0\0\0\x01\0\x12\x01\x03\0\x01\0\0\0\x06\0\0\0\0\0\0\0".to_vec(),
            )
            .unwrap();
        image::RgbImage::new(2000, 1000)
            .write_with_encoder(encoder)
            .unwrap();
        let file = dir.path().join("inline.jpg");
        let jpeg = render(&file, "image/jpeg", &bytes, Picture::Inline).unwrap();
        let preview = image::load_from_memory(&jpeg).unwrap();
        assert_eq!((preview.width(), preview.height()), (800, 1600));
        assert!(render(&file, "image/jpeg", &jpeg, Picture::Inline).is_none());
        assert!(render(&file, "image/png", &png(2000, 800), Picture::Inline).is_none());
    }

    #[test]
    fn a_changed_image_gets_a_new_cache_key() {
        let dir = tempfile::tempdir().unwrap();
        let image = dir.path().join("photo.png");
        std::fs::write(&image, png(10, 10)).unwrap();
        let before = cache_path(dir.path(), &image, Picture::Card).unwrap();
        std::fs::write(&image, png(20, 10)).unwrap();
        assert_ne!(
            cache_path(dir.path(), &image, Picture::Card).unwrap(),
            before
        );
    }

    #[test]
    fn concurrent_writers_never_share_a_staging_file() {
        let dir = tempfile::tempdir().unwrap();
        let cache_file = dir.path().join("cache").join("a.jpg");
        let original = png(1200, 800);
        std::thread::scope(|scope| {
            for _ in 0..8 {
                scope.spawn(|| render(&cache_file, "image/png", &original, Picture::Card).unwrap());
            }
        });
        let cached = image::load_from_memory(&std::fs::read(&cache_file).unwrap()).unwrap();
        assert_eq!((cached.width(), cached.height()), (960, 640));
        let leftovers = std::fs::read_dir(dir.path().join("cache")).unwrap().count();
        assert_eq!(leftovers, 1, "staging files left behind");
    }

    /// A one-page US Letter PDF with a black square in its top left corner.
    fn letter_pdf() -> Vec<u8> {
        let content = "0 0 0 rg 0 692 100 100 re f";
        format!(
            "%PDF-1.4\n1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj\n\
             2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj\n\
             3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R >> endobj\n\
             4 0 obj << /Length {} >> stream\n{content}\nendstream endobj\n\
             trailer << /Root 1 0 R >>\n%%EOF\n",
            content.len()
        )
        .into_bytes()
    }

    #[cfg(any(target_os = "macos", target_os = "ios"))]
    #[test]
    fn a_pdf_shows_its_first_page_from_the_top() {
        let dir = tempfile::tempdir().unwrap();
        let jpeg = render(
            &dir.path().join("deck.jpg"),
            "application/pdf",
            &letter_pdf(),
            Picture::Card,
        )
        .unwrap();
        let page = image::load_from_memory(&jpeg).unwrap().to_rgb8();
        assert_eq!((page.width(), page.height()), (742, 960));
        // The square sits top left; the rest of the page is white.
        assert!(page.get_pixel(20, 20).0.iter().all(|&channel| channel < 40));
        assert!(page
            .get_pixel(600, 800)
            .0
            .iter()
            .all(|&channel| channel > 215));
    }

    #[cfg(not(any(target_os = "macos", target_os = "ios")))]
    #[test]
    fn a_pdf_off_apple_keeps_its_icon() {
        let dir = tempfile::tempdir().unwrap();
        assert!(render(
            &dir.path().join("deck.jpg"),
            "application/pdf",
            &letter_pdf(),
            Picture::Card
        )
        .is_none());
    }

    #[test]
    fn an_undecodable_original_is_left_to_the_caller() {
        let dir = tempfile::tempdir().unwrap();
        assert!(render(
            &dir.path().join("x.jpg"),
            "image/gif",
            b"GIF89a not decodable",
            Picture::Card
        )
        .is_none());
    }

    #[test]
    fn each_picture_of_a_file_has_its_own_cache_file() {
        let dir = tempfile::tempdir().unwrap();
        let image = dir.path().join("deck.pdf");
        std::fs::write(&image, letter_pdf()).unwrap();
        let card = cache_path(dir.path(), &image, Picture::Card).unwrap();
        assert_ne!(
            card,
            cache_path(dir.path(), &image, Picture::Inline).unwrap()
        );
        let first = cache_path(dir.path(), &image, Picture::PdfPage(1)).unwrap();
        let second = cache_path(dir.path(), &image, Picture::PdfPage(2)).unwrap();
        assert_ne!(card, first);
        assert_ne!(first, second);
    }

    #[test]
    fn a_pdf_page_is_only_ever_a_pdf_s() {
        let dir = tempfile::tempdir().unwrap();
        assert!(render(
            &dir.path().join("p.jpg"),
            "image/png",
            &png(10, 10),
            Picture::PdfPage(1)
        )
        .is_none());
    }

    #[cfg(any(target_os = "macos", target_os = "ios"))]
    #[test]
    fn a_pdf_page_reads_at_full_size_and_a_missing_one_is_none() {
        let dir = tempfile::tempdir().unwrap();
        let jpeg = render(
            &dir.path().join("p1.jpg"),
            "application/pdf",
            &letter_pdf(),
            Picture::PdfPage(1),
        )
        .unwrap();
        let page = image::load_from_memory(&jpeg).unwrap();
        assert_eq!(page.height(), PDF_PAGE_LONG_EDGE);
        assert!(render(
            &dir.path().join("p2.jpg"),
            "application/pdf",
            &letter_pdf(),
            Picture::PdfPage(2)
        )
        .is_none());
        assert_eq!(
            super::super::pdf_page::page_sizes(&letter_pdf()).unwrap(),
            vec![super::super::pdf_page::PdfPageSize {
                width: 612.0,
                height: 792.0
            }]
        );
    }
}
