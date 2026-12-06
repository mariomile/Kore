//! A PDF's pages as pictures, drawn by Core Graphics, the renderer Preview
//! and Quick Look use, on macOS and iOS alike: the first page for its card
//! (a folder page, a note), every page for its own screen on iPhone, where
//! the webview can't show a whole PDF. Nothing else of the document runs: no
//! scripts, forms, or links.

/// One page's upright size in points (a page turned a quarter is reported
/// on its side), which is the shape its picture will have.
#[derive(Debug, Clone, Copy, PartialEq, serde::Serialize)]
pub struct PdfPageSize {
    pub width: f64,
    pub height: f64,
}

#[cfg(any(target_os = "macos", target_os = "ios"))]
mod apple {
    use objc2_core_foundation::{CFData, CFRetained, CGFloat, CGPoint, CGRect, CGSize};
    use objc2_core_graphics::{
        CGBitmapContextCreate, CGColorSpace, CGContext, CGDataProvider, CGImageAlphaInfo,
        CGInterpolationQuality, CGPDFBox, CGPDFDocument, CGPDFPage,
    };

    use super::PdfPageSize;

    /// The document, or None when Core Graphics can't open it or it's locked.
    fn open(pdf: &[u8]) -> Option<CFRetained<CGPDFDocument>> {
        let data = CFData::from_bytes(pdf);
        let provider = CGDataProvider::with_cf_data(Some(&data))?;
        let document = CGPDFDocument::with_provider(Some(&provider))?;
        CGPDFDocument::is_unlocked(Some(&document)).then_some(document)
    }

    fn upright_size(page: &CGPDFPage) -> PdfPageSize {
        let crop = CGPDFPage::box_rect(Some(page), CGPDFBox::CropBox).size;
        // A page turned a quarter shows its box on its side.
        let turned = CGPDFPage::rotation_angle(Some(page)).rem_euclid(180) == 90;
        let (width, height) = if turned {
            (crop.height, crop.width)
        } else {
            (crop.width, crop.height)
        };
        PdfPageSize { width, height }
    }

    pub fn page_sizes(pdf: &[u8]) -> Option<Vec<PdfPageSize>> {
        let document = open(pdf)?;
        let count = CGPDFDocument::number_of_pages(Some(&document));
        (1..=count)
            .map(|number| {
                CGPDFDocument::page(Some(&document), number).map(|page| upright_size(&page))
            })
            .collect()
    }

    pub fn page(pdf: &[u8], number: usize, long_edge: u32) -> Option<image::RgbImage> {
        let document = open(pdf)?;
        let page = CGPDFDocument::page(Some(&document), number)?;
        let PdfPageSize { width, height } = upright_size(&page);
        if !(width > 0.0 && height > 0.0) {
            return None;
        }
        let scale = CGFloat::from(long_edge) / width.max(height);
        let pixels_wide = (width * scale).round().max(1.0) as usize;
        let pixels_high = (height * scale).round().max(1.0) as usize;
        let mut pixels = vec![0_u8; pixels_wide * pixels_high * 4];
        let space = CGColorSpace::new_device_rgb()?;
        // SAFETY: `pixels` holds `pixels_high` rows of `pixels_wide * 4` bytes
        // and outlives `context`, which is dropped below before it is read.
        let context = unsafe {
            CGBitmapContextCreate(
                pixels.as_mut_ptr().cast(),
                pixels_wide,
                pixels_high,
                8,
                pixels_wide * 4,
                Some(&space),
                CGImageAlphaInfo::NoneSkipLast.0,
            )
        }?;
        let canvas = CGRect::new(
            CGPoint::ZERO,
            CGSize::new(pixels_wide as CGFloat, pixels_high as CGFloat),
        );
        CGContext::set_rgb_fill_color(Some(&context), 1.0, 1.0, 1.0, 1.0);
        CGContext::fill_rect(Some(&context), canvas);
        CGContext::set_interpolation_quality(Some(&context), CGInterpolationQuality::High);
        // The page's own transform only turns and places it (the rect is the
        // page's size, so it never scales); the scale draws it at the asked size.
        CGContext::scale_ctm(Some(&context), scale, scale);
        let page_rect = CGRect::new(CGPoint::ZERO, CGSize::new(width, height));
        CGContext::concat_ctm(
            Some(&context),
            CGPDFPage::drawing_transform(Some(&page), CGPDFBox::CropBox, page_rect, 0, true),
        );
        CGContext::draw_pdf_page(Some(&context), Some(&page));
        drop(context);

        // A bitmap context's memory runs top row first, as `image` expects.
        let rgb = pixels
            .as_chunks::<4>()
            .0
            .iter()
            .flat_map(|pixel| [pixel[0], pixel[1], pixel[2]])
            .collect();
        image::RgbImage::from_raw(pixels_wide as u32, pixels_high as u32, rgb)
    }
}

/// Every page's size, in order, or None for a document Core Graphics can't
/// open (a locked one too). Empty for a document without pages.
pub(super) fn page_sizes(pdf: &[u8]) -> Option<Vec<PdfPageSize>> {
    #[cfg(any(target_os = "macos", target_os = "ios"))]
    return apple::page_sizes(pdf);
    #[cfg(not(any(target_os = "macos", target_os = "ios")))]
    {
        let _ = pdf;
        None
    }
}

/// Page `number` (from 1) of `pdf`, white behind it, `long_edge` pixels on
/// its longer side. None for a document Core Graphics can't open, a locked
/// one, a page it doesn't have, and anywhere but Apple's systems (a card then
/// keeps its icon).
pub(super) fn page(pdf: &[u8], number: usize, long_edge: u32) -> Option<image::RgbImage> {
    #[cfg(any(target_os = "macos", target_os = "ios"))]
    return apple::page(pdf, number, long_edge);
    #[cfg(not(any(target_os = "macos", target_os = "ios")))]
    {
        let _ = (pdf, number, long_edge);
        None
    }
}
