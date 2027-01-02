//! Paints a scene's drawing list with Direct2D.

use veylit_core::color::{Color, ink};
use veylit_core::scene::{Item, Rect};
use windows::Win32::Graphics::Direct2D::Common::*;
use windows::Win32::Graphics::Direct2D::*;
use windows::core::Result;
use windows_numerics::{Matrix3x2, Vector2};

use super::gfx::Gfx;

pub fn rectf(r: Rect) -> D2D_RECT_F {
    D2D_RECT_F { left: r.x, top: r.y, right: r.right(), bottom: r.bottom() }
}

pub fn colorf(c: Color) -> D2D1_COLOR_F {
    D2D1_COLOR_F { r: c.r, g: c.g, b: c.b, a: c.a }
}

fn rounded(r: Rect, radius: f32) -> D2D1_ROUNDED_RECT {
    let radius = radius.min(r.w / 2.0).min(r.h / 2.0).max(0.0);
    D2D1_ROUNDED_RECT { rect: rectf(r), radiusX: radius, radiusY: radius }
}

fn stops(dc: &ID2D1DeviceContext, from: Color, to: Color) -> Result<ID2D1GradientStopCollection> {
    let list = [D2D1_GRADIENT_STOP { position: 0.0, color: colorf(from) }, D2D1_GRADIENT_STOP { position: 1.0, color: colorf(to) }];
    unsafe { dc.cast_target().CreateGradientStopCollection(&list, D2D1_GAMMA_2_2, D2D1_EXTEND_MODE_CLAMP) }
}

trait CastTarget {
    fn cast_target(&self) -> &ID2D1RenderTarget;
}
impl CastTarget for ID2D1DeviceContext {
    fn cast_target(&self) -> &ID2D1RenderTarget {
        self
    }
}

pub fn paint(gfx: &Gfx, dc: &ID2D1DeviceContext, items: &[Item]) -> Result<()> {
    unsafe {
        let solid = dc.CreateSolidColorBrush(&colorf(ink::PRIMARY), None)?;
        for item in items {
            match item {
                Item::Fill { rect, radius, color } => {
                    solid.SetColor(&colorf(*color));
                    dc.FillRoundedRectangle(&rounded(*rect, *radius), &solid);
                }
                Item::Gradient { rect, radius, from, to } => {
                    let props = D2D1_LINEAR_GRADIENT_BRUSH_PROPERTIES {
                        startPoint: Vector2 { x: rect.x, y: rect.y },
                        endPoint: Vector2 { x: rect.x, y: rect.bottom() },
                    };
                    let brush = dc.CreateLinearGradientBrush(&props, None, &stops(dc, *from, *to)?)?;
                    dc.FillRoundedRectangle(&rounded(*rect, *radius), &brush);
                }
                Item::Stroke { rect, radius, width, color } => {
                    solid.SetColor(&colorf(*color));
                    dc.DrawRoundedRectangle(&rounded(rect.inset(width / 2.0), radius - width / 2.0), &solid, *width, None);
                }
                Item::Text { rect, text, style, bold, align, lines, color } => {
                    solid.SetColor(&colorf(*color));
                    let format = gfx.text_format(*style, *bold, *align, *lines > 1)?;
                    let wide: Vec<u16> = text.encode_utf16().collect();
                    let height = if *lines > 1 { rect.h.min(style.line() * *lines as f32) } else { rect.h };
                    let layout = gfx.dwrite.CreateTextLayout(&wide, &format, rect.w, height)?;
                    let options = if *lines > 1 {
                        D2D1_DRAW_TEXT_OPTIONS_ENABLE_COLOR_FONT | D2D1_DRAW_TEXT_OPTIONS_CLIP
                    } else {
                        D2D1_DRAW_TEXT_OPTIONS_ENABLE_COLOR_FONT
                    };
                    dc.cast_target().DrawTextLayout(Vector2 { x: rect.x, y: rect.y }, &layout, &solid, options);
                }
                Item::Icon { rect, glyph, size, color } => {
                    solid.SetColor(&colorf(*color));
                    let format = gfx.icon_format(*size)?;
                    let mut buffer = [0u16; 2];
                    let wide = glyph.encode_utf16(&mut buffer);
                    let layout = gfx.dwrite.CreateTextLayout(wide, &format, rect.w, rect.h)?;
                    dc.cast_target().DrawTextLayout(Vector2 { x: rect.x, y: rect.y }, &layout, &solid, D2D1_DRAW_TEXT_OPTIONS_NONE);
                }
                Item::Image { rect, radius, image, fade } => {
                    let Some(bitmap) = gfx.bitmap(dc, image) else { continue };
                    let size = bitmap.GetPixelSize();
                    // Fill the box and crop what hangs over, like a cover in a frame.
                    let scale = (rect.w / size.width as f32).max(rect.h / size.height as f32);
                    let x = rect.x + (rect.w - size.width as f32 * scale) / 2.0;
                    let y = rect.y + (rect.h - size.height as f32 * scale) / 2.0;
                    let props = D2D1_BITMAP_BRUSH_PROPERTIES1 {
                        extendModeX: D2D1_EXTEND_MODE_CLAMP,
                        extendModeY: D2D1_EXTEND_MODE_CLAMP,
                        interpolationMode: D2D1_INTERPOLATION_MODE_HIGH_QUALITY_CUBIC,
                    };
                    let place = Matrix3x2 { m11: scale, m12: 0.0, m21: 0.0, m22: scale, m31: x, m32: y };
                    let brush = dc.CreateBitmapBrush(&bitmap, Some(&props), Some(&D2D1_BRUSH_PROPERTIES { opacity: *fade, transform: place }))?;
                    dc.FillRoundedRectangle(&rounded(*rect, *radius), &brush);
                }
                Item::Ring { rect, width, progress, color, track } => {
                    let r = (rect.w.min(rect.h) - width) / 2.0;
                    let (cx, cy) = (rect.x + rect.w / 2.0, rect.y + rect.h / 2.0);
                    let whole = D2D1_ELLIPSE { point: Vector2 { x: cx, y: cy }, radiusX: r, radiusY: r };
                    solid.SetColor(&colorf(*track));
                    dc.DrawEllipse(&whole, &solid, *width, None);
                    solid.SetColor(&colorf(*color));
                    let p = progress.clamp(0.0, 1.0);
                    if p > 0.999 {
                        dc.DrawEllipse(&whole, &solid, *width, None);
                    } else if p > 0.001 {
                        let factory = dc.GetFactory()?;
                        let path = factory.CreatePathGeometry()?;
                        let sink = path.Open()?;
                        let angle = p * std::f32::consts::TAU;
                        sink.BeginFigure(Vector2 { x: cx, y: cy - r }, D2D1_FIGURE_BEGIN_HOLLOW);
                        sink.AddArc(&D2D1_ARC_SEGMENT {
                            point: Vector2 { x: cx + r * angle.sin(), y: cy - r * angle.cos() },
                            size: D2D_SIZE_F { width: r, height: r },
                            rotationAngle: 0.0,
                            sweepDirection: D2D1_SWEEP_DIRECTION_CLOCKWISE,
                            arcSize: if p > 0.5 { D2D1_ARC_SIZE_LARGE } else { D2D1_ARC_SIZE_SMALL },
                        });
                        sink.EndFigure(D2D1_FIGURE_END_OPEN);
                        sink.Close()?;
                        let round = D2D1_STROKE_STYLE_PROPERTIES {
                            startCap: D2D1_CAP_STYLE_ROUND,
                            endCap: D2D1_CAP_STYLE_ROUND,
                            ..Default::default()
                        };
                        let style = factory.CreateStrokeStyle(&round, None)?;
                        dc.DrawGeometry(&path, &solid, *width, &style);
                    }
                }
                Item::Glow { rect, color } => {
                    let props = D2D1_RADIAL_GRADIENT_BRUSH_PROPERTIES {
                        center: Vector2 { x: rect.x + rect.w / 2.0, y: rect.y + rect.h / 2.0 },
                        gradientOriginOffset: Vector2::default(),
                        radiusX: rect.w / 2.0,
                        radiusY: rect.h / 2.0,
                    };
                    // Three stops fall off the way light does; two would show a hard middle.
                    let list = [(0.0, 1.0), (0.35, 0.55), (0.7, 0.15), (1.0, 0.0)]
                        .map(|(position, a)| D2D1_GRADIENT_STOP { position, color: colorf(color.alpha(color.a * a)) });
                    let stops = dc.cast_target().CreateGradientStopCollection(&list, D2D1_GAMMA_2_2, D2D1_EXTEND_MODE_CLAMP)?;
                    let brush = dc.CreateRadialGradientBrush(&props, None, &stops)?;
                    dc.FillRectangle(&rectf(*rect), &brush);
                }
                Item::PushClip { rect, radius } => {
                    let shape = dc.GetFactory()?.CreateRoundedRectangleGeometry(&rounded(*rect, *radius))?;
                    let params = D2D1_LAYER_PARAMETERS {
                        contentBounds: rectf(*rect),
                        geometricMask: std::mem::ManuallyDrop::new(Some(shape.into())),
                        maskAntialiasMode: D2D1_ANTIALIAS_MODE_PER_PRIMITIVE,
                        maskTransform: Matrix3x2::identity(),
                        opacity: 1.0,
                        ..Default::default()
                    };
                    dc.cast_target().PushLayer(&params, None);
                    drop(std::mem::ManuallyDrop::into_inner(params.geometricMask));
                }
                Item::PopClip => dc.PopLayer(),
            }
        }
    }
    Ok(())
}
