//! Turning files of picture bytes into pixels we can paint. Safe on any thread.

use std::sync::Arc;

use windows::Win32::Foundation::GENERIC_READ;
use windows::Win32::Graphics::Imaging::*;
use windows::Win32::System::Com::{CLSCTX_INPROC_SERVER, CoCreateInstance, IStream};
use windows::core::Result;

use super::gfx::Pixels;

pub fn factory() -> Result<IWICImagingFactory> {
    unsafe { CoCreateInstance(&CLSID_WICImagingFactory, None, CLSCTX_INPROC_SERVER) }
}

/// Reads a PNG, JPEG or anything else Windows knows, no bigger than `most` on its longer side.
/// `square` keeps only the middle, for covers.
pub fn decode(stream: &IStream, most: u32, square: bool) -> Result<Pixels> {
    unsafe {
        let f = factory()?;
        let frame = f.CreateDecoderFromStream(stream, std::ptr::null(), WICDecodeMetadataCacheOnDemand)?.GetFrame(0)?;
        from_source(&f, &frame.cast_source()?, most, square)
    }
}

trait Source {
    fn cast_source(&self) -> Result<IWICBitmapSource>;
}
impl<T: windows::core::Interface> Source for T {
    fn cast_source(&self) -> Result<IWICBitmapSource> {
        self.cast()
    }
}

pub fn from_source(f: &IWICImagingFactory, source: &IWICBitmapSource, most: u32, square: bool) -> Result<Pixels> {
    unsafe {
        let (mut w, mut h) = (0, 0);
        source.GetSize(&mut w, &mut h)?;
        let mut from = source.clone();
        if square && w != h {
            let side = w.min(h);
            let clip = f.CreateBitmapClipper()?;
            clip.Initialize(&from, &WICRect { X: ((w - side) / 2) as i32, Y: ((h - side) / 2) as i32, Width: side as i32, Height: side as i32 })?;
            from = clip.cast_source()?;
            (w, h) = (side, side);
        }
        let k = most as f32 / w.max(h).max(1) as f32;
        if k < 1.0 {
            (w, h) = (((w as f32 * k).round() as u32).max(1), ((h as f32 * k).round() as u32).max(1));
            let scaled = f.CreateBitmapScaler()?;
            scaled.Initialize(&from, w, h, WICBitmapInterpolationModeHighQualityCubic)?;
            from = scaled.cast_source()?;
        }
        let plain = f.CreateFormatConverter()?;
        plain.Initialize(&from, &GUID_WICPixelFormat32bppPBGRA, WICBitmapDitherTypeNone, None, 0.0, WICBitmapPaletteTypeCustom)?;
        let mut data = vec![0u8; (w * h * 4) as usize];
        plain.CopyPixels(std::ptr::null(), w * 4, &mut data)?;
        Ok(Pixels { w, h, data: Arc::new(data) })
    }
}

/// The same, straight from a file.
pub fn decode_file(path: &str, most: u32) -> Result<Pixels> {
    unsafe {
        let f = factory()?;
        let frame = f.CreateDecoderFromFilename(&windows::core::HSTRING::from(path), None, GENERIC_READ, WICDecodeMetadataCacheOnDemand)?.GetFrame(0)?;
        from_source(&f, &frame.cast_source()?, most, false)
    }
}
