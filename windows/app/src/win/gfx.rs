//! The graphics device: one Direct2D device that draws words and pictures onto surfaces
//! the compositor owns. It only works when something changes; movement is the compositor's job.

use std::cell::RefCell;
use std::collections::HashMap;

use veylit_core::scene::{Align, ImageKey, Type};
use windows::Foundation::Size;
use windows::Graphics::DirectX::{DirectXAlphaMode, DirectXPixelFormat};
use windows::UI::Composition::{CompositionDrawingSurface, CompositionGraphicsDevice, CompositionSurfaceBrush, Compositor};
use windows::Win32::Foundation::{HMODULE, POINT, SIZE};
use windows::Win32::Graphics::Direct2D::Common::*;
use windows::Win32::Graphics::Direct2D::*;
use windows::Win32::Graphics::Direct3D::*;
use windows::Win32::Graphics::Direct3D11::*;
use windows::Win32::Graphics::DirectWrite::*;
use windows::Win32::Graphics::Dxgi::Common::*;
use windows::Win32::Graphics::Dxgi::IDXGIDevice;
use windows::Win32::System::WinRT::Composition::{ICompositionDrawingSurfaceInterop, ICompositionGraphicsDeviceInterop, ICompositorInterop};
use windows::core::{HSTRING, Interface, Result, w};
use windows_numerics::Matrix3x2;

/// Pixels ready to upload: BGRA, premultiplied.
#[derive(Clone)]
pub struct Pixels {
    pub w: u32,
    pub h: u32,
    pub data: std::sync::Arc<Vec<u8>>,
}

pub struct Gfx {
    pub compositor: Compositor,
    device: RefCell<CompositionGraphicsDevice>,
    pub dwrite: IDWriteFactory,
    formats: RefCell<HashMap<(Type, bool, Align, bool), IDWriteTextFormat>>,
    icon_formats: RefCell<HashMap<u32, IDWriteTextFormat>>,
    text_family: HSTRING,
    icon_family: HSTRING,
    pixels: RefCell<HashMap<ImageKey, Pixels>>,
    bitmaps: RefCell<HashMap<ImageKey, ID2D1Bitmap1>>,
}

/// A picture the compositor shows, sized in real pixels.
pub struct Surface {
    surface: CompositionDrawingSurface,
    pub brush: CompositionSurfaceBrush,
    pub w: i32,
    pub h: i32,
}

fn d2d_device() -> Result<ID2D1Device> {
    unsafe {
        let mut found = None;
        // No graphics card, or a broken driver: Windows' own software renderer still works.
        for kind in [D3D_DRIVER_TYPE_HARDWARE, D3D_DRIVER_TYPE_WARP] {
            let mut d3d: Option<ID3D11Device> = None;
            let flags = D3D11_CREATE_DEVICE_BGRA_SUPPORT | D3D11_CREATE_DEVICE_SINGLETHREADED;
            if D3D11CreateDevice(None, kind, HMODULE::default(), flags, None, D3D11_SDK_VERSION, Some(&mut d3d), None, None).is_ok() {
                found = d3d;
                break;
            }
        }
        let d3d = found.ok_or_else(windows::core::Error::from_thread)?;
        D2D1CreateDevice(&d3d.cast::<IDXGIDevice>()?, None)
    }
}

impl Gfx {
    /// Needs a dispatcher queue on this thread first.
    pub fn new() -> Result<Self> {
        let compositor = Compositor::new()?;
        let d2d = d2d_device()?;
        unsafe {
            let device = compositor.cast::<ICompositorInterop>()?.CreateGraphicsDevice(&d2d)?;
            let dwrite: IDWriteFactory = DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED)?;
            let first = |names: &[&str]| -> HSTRING {
                let mut fonts = None;
                let _ = dwrite.GetSystemFontCollection(&mut fonts, false);
                let Some(fonts) = fonts else { return names[names.len() - 1].into() };
                for n in names {
                    let (mut index, mut exists) = (0, Default::default());
                    let name = HSTRING::from(*n);
                    if fonts.FindFamilyName(&name, &mut index, &mut exists).is_ok() && exists.as_bool() {
                        return name;
                    }
                }
                names[names.len() - 1].into()
            };
            let text_family = first(&["Segoe UI Variable Text", "Segoe UI Variable", "Segoe UI"]);
            let icon_family = first(&["Segoe Fluent Icons", "Segoe MDL2 Assets"]);
            Ok(Self {
                compositor,
                device: RefCell::new(device),
                dwrite,
                formats: Default::default(),
                icon_formats: Default::default(),
                text_family,
                icon_family,
                pixels: Default::default(),
                bitmaps: Default::default(),
            })
        }
    }

    /// The graphics card went away (driver update, laptop switching cards). Start again on a new one.
    pub fn rebuild_device(&self) -> Result<()> {
        self.bitmaps.borrow_mut().clear();
        let d2d = d2d_device()?;
        unsafe { self.device.borrow().cast::<ICompositionGraphicsDeviceInterop>()?.SetRenderingDevice(&d2d) }
    }

    pub fn surface(&self, w: i32, h: i32) -> Result<Surface> {
        let (w, h) = (w.max(1), h.max(1));
        let surface = self.device.borrow().CreateDrawingSurface(
            Size { Width: w as f32, Height: h as f32 },
            DirectXPixelFormat::B8G8R8A8UIntNormalized,
            DirectXAlphaMode::Premultiplied,
        )?;
        let brush = self.compositor.CreateSurfaceBrushWithSurface(&surface)?;
        Ok(Surface { surface, brush, w, h })
    }

    /// Draws onto a surface. Inside `f`, one unit is one point, whatever the display's scale.
    pub fn draw(&self, s: &Surface, scale: f32, f: impl Fn(&ID2D1DeviceContext) -> Result<()>) -> Result<()> {
        let once = || unsafe {
            let interop: ICompositionDrawingSurfaceInterop = s.surface.cast()?;
            let mut at = POINT::default();
            let dc: ID2D1DeviceContext = interop.BeginDraw(None, &mut at)?;
            dc.SetDpi(96.0 * scale, 96.0 * scale);
            dc.SetTransform(&Matrix3x2::translation(at.x as f32 / scale, at.y as f32 / scale));
            dc.SetTextAntialiasMode(D2D1_TEXT_ANTIALIAS_MODE_GRAYSCALE);
            dc.Clear(None);
            let drawn = f(&dc);
            interop.EndDraw()?;
            drawn
        };
        once().or_else(|_| {
            self.rebuild_device()?;
            once()
        })
    }

    pub fn resize(&self, s: &mut Surface, w: i32, h: i32) -> Result<()> {
        if (s.w, s.h) != (w, h) {
            unsafe { s.surface.cast::<ICompositionDrawingSurfaceInterop>()?.Resize(SIZE { cx: w.max(1), cy: h.max(1) })? };
            (s.w, s.h) = (w, h);
        }
        Ok(())
    }

    pub fn text_format(&self, style: Type, bold: bool, align: Align, wrap: bool) -> Result<IDWriteTextFormat> {
        if let Some(f) = self.formats.borrow().get(&(style, bold, align, wrap)) {
            return Ok(f.clone());
        }
        unsafe {
            let weight = if bold { DWRITE_FONT_WEIGHT_SEMI_BOLD } else { DWRITE_FONT_WEIGHT_NORMAL };
            let f = self.dwrite.CreateTextFormat(
                &self.text_family,
                None,
                weight,
                DWRITE_FONT_STYLE_NORMAL,
                DWRITE_FONT_STRETCH_NORMAL,
                style.size(),
                w!(""),
            )?;
            f.SetTextAlignment(match align {
                Align::Start => DWRITE_TEXT_ALIGNMENT_LEADING,
                Align::Center => DWRITE_TEXT_ALIGNMENT_CENTER,
                Align::End => DWRITE_TEXT_ALIGNMENT_TRAILING,
            })?;
            f.SetParagraphAlignment(if wrap { DWRITE_PARAGRAPH_ALIGNMENT_NEAR } else { DWRITE_PARAGRAPH_ALIGNMENT_CENTER })?;
            f.SetWordWrapping(if wrap { DWRITE_WORD_WRAPPING_WRAP } else { DWRITE_WORD_WRAPPING_NO_WRAP })?;
            if wrap {
                f.SetLineSpacing(DWRITE_LINE_SPACING_METHOD_UNIFORM, style.line(), style.line() * 0.78)?;
            }
            let sign = self.dwrite.CreateEllipsisTrimmingSign(&f)?;
            f.SetTrimming(&DWRITE_TRIMMING { granularity: DWRITE_TRIMMING_GRANULARITY_CHARACTER, delimiter: 0, delimiterCount: 0 }, &sign)?;
            self.formats.borrow_mut().insert((style, bold, align, wrap), f.clone());
            Ok(f)
        }
    }

    pub fn icon_format(&self, size: f32) -> Result<IDWriteTextFormat> {
        let key = (size * 4.0) as u32;
        if let Some(f) = self.icon_formats.borrow().get(&key) {
            return Ok(f.clone());
        }
        unsafe {
            let f = self.dwrite.CreateTextFormat(
                &self.icon_family,
                None,
                DWRITE_FONT_WEIGHT_NORMAL,
                DWRITE_FONT_STYLE_NORMAL,
                DWRITE_FONT_STRETCH_NORMAL,
                size,
                w!(""),
            )?;
            f.SetTextAlignment(DWRITE_TEXT_ALIGNMENT_CENTER)?;
            f.SetParagraphAlignment(DWRITE_PARAGRAPH_ALIGNMENT_CENTER)?;
            f.SetWordWrapping(DWRITE_WORD_WRAPPING_NO_WRAP)?;
            self.icon_formats.borrow_mut().insert(key, f.clone());
            Ok(f)
        }
    }

    pub fn put_image(&self, key: ImageKey, pixels: Pixels) {
        self.bitmaps.borrow_mut().remove(&key);
        self.pixels.borrow_mut().insert(key, pixels);
    }

    pub fn has_image(&self, key: &ImageKey) -> bool {
        self.pixels.borrow().contains_key(key)
    }

    /// Lets go of every picture that isn't wanted any more.
    pub fn keep_images(&self, wanted: impl Fn(&ImageKey) -> bool) {
        self.pixels.borrow_mut().retain(|k, _| wanted(k));
        self.bitmaps.borrow_mut().retain(|k, _| wanted(k));
    }

    pub fn bitmap(&self, dc: &ID2D1DeviceContext, key: &ImageKey) -> Option<ID2D1Bitmap1> {
        if let Some(b) = self.bitmaps.borrow().get(key) {
            return Some(b.clone());
        }
        let p = self.pixels.borrow().get(key)?.clone();
        if p.data.len() < (p.w * p.h * 4) as usize {
            return None;
        }
        let props = D2D1_BITMAP_PROPERTIES1 {
            pixelFormat: D2D1_PIXEL_FORMAT { format: DXGI_FORMAT_B8G8R8A8_UNORM, alphaMode: D2D1_ALPHA_MODE_PREMULTIPLIED },
            dpiX: 96.0,
            dpiY: 96.0,
            ..Default::default()
        };
        let size = D2D_SIZE_U { width: p.w, height: p.h };
        let b = unsafe { dc.CreateBitmap(size, Some(p.data.as_ptr().cast()), p.w * 4, &props) }.ok()?;
        self.bitmaps.borrow_mut().insert(key.clone(), b.clone());
        Some(b)
    }
}
