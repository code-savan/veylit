//! What the compositor shows: the island's body, its soft shadow and glow, and the content.
//!
//! The body's size lives in one small set of numbers (`w`, `h`, `r`, `top`). Every layer is tied
//! to those numbers by an expression, and only the numbers are animated, with springs, by
//! Windows' compositor. So it moves at the display's full speed and never waits for this app.

use veylit_core::color::Color;
use veylit_core::motion::{Moving, Spring, Tokens};
use veylit_core::scene::{Live, Rect, Scene};
use veylit_core::shade::soft_square;
use windows::Foundation::{IReference, PropertyValue, TimeSpan};
use windows::UI::Composition::Desktop::DesktopWindowTarget;
use windows::UI::Composition::*;
use windows::Win32::Foundation::HWND;
use windows::Win32::Graphics::Dwm::{DWMWA_USE_HOSTBACKDROPBRUSH, DwmSetWindowAttribute};
use windows::Win32::System::WinRT::Composition::ICompositorDesktopInterop;
use windows::core::{BOOL, HSTRING, Interface, Result};
use windows_numerics::{Vector2, Vector3};

use super::gfx::{Gfx, Surface};
use super::paint::{colorf, paint};

/// How far the shadow and the glow reach past the body, in points.
const SHADOW: f32 = 30.0;
const GLOW: f32 = 44.0;
/// Softness is drawn for this corner; it still fits the smallest pill.
const SOFT_CORNER: f32 = 10.0;

pub fn seconds(s: f32) -> TimeSpan {
    TimeSpan { duration: (s as f64 * 1e7) as i64 }
}

pub fn ui_color(c: Color) -> windows::UI::Color {
    let [r, g, b, a] = c.bytes();
    windows::UI::Color { A: a, R: r, G: g, B: b }
}

fn v2(x: f32, y: f32) -> Vector2 {
    Vector2 { x: x, y: y }
}
fn v3(x: f32, y: f32) -> Vector3 {
    Vector3 { x: x, y: y, z: 0.0 }
}
fn s(text: &str) -> HSTRING {
    HSTRING::from(text)
}

/// The island's shape in points.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Shape {
    pub w: f32,
    pub h: f32,
    pub r: f32,
    pub top: f32,
}

#[derive(Clone, Copy, PartialEq, Debug)]
pub struct Look {
    /// Blur what's behind, or a plain dark body when Windows can't or the user said no.
    pub blur: bool,
    /// Growing out of the screen's edge instead of floating.
    pub edge: bool,
}

struct Layer {
    visual: ContainerVisual,
    sprite: SpriteVisual,
    surface: Surface,
    lives: Vec<(Live, Visual)>,
    w: f32,
}

pub struct Stage {
    _target: DesktopWindowTarget,
    root: ContainerVisual,
    props: CompositionPropertySet,
    island: ContainerVisual,
    glow: SpriteVisual,
    content: ContainerVisual,
    layer: Option<Layer>,
    leaving: Vec<(f64, ContainerVisual)>,
    shape: [Moving; 4],
    scale: f32,
}

impl Stage {
    pub fn new(gfx: &Gfx, hwnd: HWND, width: f32, scale: f32, look: Look, start: Shape) -> Result<Self> {
        let c = &gfx.compositor;
        let target = unsafe {
            if look.blur {
                let on = BOOL::from(true);
                let _ = DwmSetWindowAttribute(hwnd, DWMWA_USE_HOSTBACKDROPBRUSH, (&raw const on).cast(), size_of::<BOOL>() as u32);
            }
            c.cast::<ICompositorDesktopInterop>()?.CreateDesktopWindowTarget(hwnd, true)?
        };
        let root = c.CreateContainerVisual()?;
        root.SetScale(Vector3 { x: scale, y: scale, z: 1.0 })?;
        target.SetRoot(&root)?;

        let props = c.CreatePropertySet()?;
        for (k, v) in [("w", start.w), ("h", start.h), ("r", start.r), ("top", start.top), ("s", 1.0), ("e", if look.edge { 1.0 } else { 0.0 })] {
            props.InsertScalar(&s(k), v)?;
        }
        let tie = |to: &CompositionObject, property: &str, expression: &str| -> Result<()> {
            let e = c.CreateExpressionAnimationWithExpression(&s(expression))?;
            e.SetReferenceParameter(&s("p"), &props)?;
            to.StartAnimation(&s(property), &e)
        };

        let island = c.CreateContainerVisual()?;
        tie(&island.cast()?, "Offset", &format!("Vector3({} - p.w / 2, p.top, 0)", width / 2.0))?;
        tie(&island.cast()?, "CenterPoint", "Vector3(p.w / 2, 0, 0)")?;
        tie(&island.cast()?, "Scale", "Vector3(p.s, p.s, 1)")?;
        root.Children()?.InsertAtTop(&island)?;

        // Shadow and glow: one small soft picture each, stretched only in the middle.
        let soft = |reach: f32, drop: f32, brush: &CompositionBrush| -> Result<SpriteVisual> {
            let v = c.CreateSpriteVisual()?;
            v.SetBrush(brush)?;
            v.SetOffset(v3(-reach, drop - reach))?;
            tie(&v.cast()?, "Size", &format!("Vector2(p.w + {0}, p.h + {0})", reach * 2.0))?;
            island.Children()?.InsertAtTop(&v)?;
            Ok(v)
        };
        let shadow = soft(SHADOW, 6.0, &soft_brush(gfx, SHADOW, Color::black(0.55))?.cast()?)?;
        shadow.SetOpacity(0.9)?;
        let glow = soft(GLOW, 4.0, &c.CreateColorBrush()?.cast()?)?;
        glow.SetOpacity(0.0)?;

        let outline = || -> Result<CompositionRoundedRectangleGeometry> {
            let g = c.CreateRoundedRectangleGeometry()?;
            // Attached to the edge, the box starts above the screen so its top corners never show.
            tie(&g.cast()?, "Size", "Vector2(p.w, p.h + p.e * 40)")?;
            tie(&g.cast()?, "Offset", "Vector2(0, -p.e * 40)")?;
            tie(&g.cast()?, "CornerRadius", "Vector2(Min(p.r, p.h / 2), Min(p.r, p.h / 2))")?;
            Ok(g)
        };
        let body = c.CreateContainerVisual()?;
        tie(&body.cast()?, "Size", "Vector2(p.w, p.h)")?;
        body.SetClip(&c.CreateGeometricClipWithGeometry(&outline()?)?)?;
        island.Children()?.InsertAtTop(&body)?;
        let fill = |brush: &CompositionBrush| -> Result<()> {
            let v = c.CreateSpriteVisual()?;
            v.SetRelativeSizeAdjustment(v2(1.0, 1.0))?;
            v.SetBrush(brush)?;
            body.Children()?.InsertAtTop(&v)
        };
        if look.blur && !look.edge {
            fill(&c.CreateHostBackdropBrush()?.cast()?)?;
            fill(&c.CreateColorBrushWithColor(ui_color(Color::rgb(0.045, 0.045, 0.055).alpha(0.66)))?.cast()?)?;
        } else {
            let solid = if look.edge { Color::black(1.0) } else { Color::rgb(0.07, 0.07, 0.08).alpha(0.97) };
            fill(&c.CreateColorBrushWithColor(ui_color(solid))?.cast()?)?;
        }
        if !look.edge {
            // Light falling on the top of the glass.
            let sheen = c.CreateLinearGradientBrush()?;
            sheen.SetStartPoint(v2(0.0, 0.0))?;
            sheen.SetEndPoint(v2(0.0, 1.0))?;
            for (at, a) in [(0.0, 0.07), (0.5, 0.015), (1.0, 0.0)] {
                sheen.ColorStops()?.Append(&c.CreateColorGradientStopWithOffsetAndColor(at, ui_color(Color::white(a)))?)?;
            }
            fill(&sheen.cast()?)?;
        }
        let content = c.CreateContainerVisual()?;
        content.SetRelativeSizeAdjustment(v2(1.0, 1.0))?;
        body.Children()?.InsertAtTop(&content)?;

        // The thin light edge.
        let rim = c.CreateShapeVisual()?;
        tie(&rim.cast()?, "Size", "Vector2(p.w, p.h)")?;
        let line = c.CreateSpriteShapeWithGeometry(&outline()?)?;
        let light = c.CreateLinearGradientBrush()?;
        light.SetStartPoint(v2(0.0, 0.0))?;
        light.SetEndPoint(v2(0.0, 1.0))?;
        let (top, low) = if look.edge { (0.0, 0.07) } else { (0.3, 0.1) };
        light.ColorStops()?.Append(&c.CreateColorGradientStopWithOffsetAndColor(0.0, ui_color(Color::white(top)))?)?;
        light.ColorStops()?.Append(&c.CreateColorGradientStopWithOffsetAndColor(1.0, ui_color(Color::white(low)))?)?;
        line.SetStrokeBrush(&light)?;
        // Half of the line is outside the picture, so this shows one sharp pixel.
        line.SetStrokeThickness(2.0 / scale.max(1.0))?;
        rim.Shapes()?.Append(&line)?;
        island.Children()?.InsertAtTop(&rim)?;

        Ok(Self {
            _target: target,
            root,
            props,
            island,
            glow,
            content,
            layer: None,
            leaving: vec![],
            shape: [start.w, start.h, start.r, start.top].map(Moving::at_rest),
            scale,
        })
    }

    pub fn show(&self, yes: bool) -> Result<()> {
        self.root.SetIsVisible(yes)
    }

    /// Springs one of the shape's numbers to a new value, carrying its speed along.
    fn spring(&self, name: &str, to: f32, velocity: f32, spring: Spring) -> Result<()> {
        let a = self.props.Compositor()?.CreateSpringScalarAnimation()?;
        a.SetPeriod(seconds(spring.response))?;
        a.SetDampingRatio(spring.damping)?;
        a.SetInitialVelocity(velocity)?;
        a.SetFinalValue(&PropertyValue::CreateSingle(to)?.cast::<IReference<f32>>()?)?;
        self.props.StartAnimation(&s(name), &a)
    }

    pub fn reshape(&mut self, to: Shape, t: &Tokens, clock: f64) -> Result<()> {
        let grows = to.h > self.shape[1].target() + 0.5 || to.w > self.shape[0].target() + 0.5;
        let (sw, sh) = if grows { (t.grow_w, t.grow_h) } else { (t.shrink, t.shrink) };
        for (i, (name, value, spring)) in [("w", to.w, sw), ("h", to.h, sh), ("r", to.r, sh), ("top", to.top, sh)].into_iter().enumerate() {
            if (self.shape[i].target() - value).abs() > 0.01 {
                let v = self.shape[i].retarget(value, spring, clock);
                self.spring(name, value, v, spring)?;
            }
        }
        Ok(())
    }

    /// A small swell when the pointer arrives, or a nudge when something is pressed.
    pub fn swell(&self, to: f32, t: &Tokens) -> Result<()> {
        self.spring("s", to, 0.0, t.snappy)
    }

    /// Colours around the island, from the record's cover. `None` turns them off.
    pub fn set_glow(&self, gfx: &Gfx, colors: Option<[Color; 2]>) -> Result<()> {
        if let Some(colors) = colors {
            let c = &gfx.compositor;
            let paint = gfx.surface(64, 1)?;
            gfx.draw(&paint, 1.0, |dc| {
                use windows::Win32::Graphics::Direct2D::Common::*;
                use windows::Win32::Graphics::Direct2D::*;
                unsafe {
                    for x in 0..64 {
                        let col = colors[0].mix(colors[1], x as f32 / 63.0);
                        let b = dc.CreateSolidColorBrush(&colorf(col), None)?;
                        dc.FillRectangle(&D2D_RECT_F { left: x as f32, top: 0.0, right: x as f32 + 1.0, bottom: 1.0 }, &b);
                    }
                }
                let _ = D2D1_ANTIALIAS_MODE_ALIASED;
                Ok(())
            })?;
            paint.brush.SetStretch(CompositionStretch::Fill)?;
            let mask = c.CreateMaskBrush()?;
            mask.SetSource(&paint.brush)?;
            mask.SetMask(&soft_brush(gfx, GLOW, Color::white(1.0))?)?;
            self.glow.SetBrush(&mask)?;
        }
        fade(&self.glow.cast()?, if colors.is_some() { 0.6 } else { 0.0 }, 0.5, 0.0)
    }

    /// Shows a scene. `fresh` swaps it in with a cross-fade; otherwise it is redrawn in place.
    pub fn present<A: Clone>(&mut self, gfx: &Gfx, scene: &Scene<A>, fresh: bool, t: &Tokens, clock: f64) -> Result<()> {
        self.sweep(clock)?;
        let (pw, ph) = ((scene.w * self.scale).ceil() as i32, (scene.h * self.scale).ceil() as i32);
        if fresh || self.layer.is_none() {
            if let Some(old) = self.layer.take() {
                fade(&old.visual.cast()?, 0.0, t.fade_out, 0.0)?;
                self.leaving.push((clock + t.fade_out as f64 + 0.05, old.visual));
            }
            let c = &gfx.compositor;
            let visual = c.CreateContainerVisual()?;
            let sprite = c.CreateSpriteVisual()?;
            let surface = gfx.surface(pw, ph)?;
            sprite.SetBrush(&surface.brush)?;
            visual.Children()?.InsertAtTop(&sprite)?;
            visual.SetOpacity(0.0)?;
            self.content.Children()?.InsertAtTop(&visual)?;
            fade(&visual.cast()?, 1.0, t.fade_in, t.content_delay)?;
            let drift = c.CreateScalarKeyFrameAnimation()?;
            drift.InsertKeyFrame(0.0, -t.slide)?;
            drift.InsertKeyFrameWithEasingFunction(1.0, 0.0, &ease_out(c)?)?;
            drift.SetDuration(seconds((t.fade_in * 2.0).max(0.01)))?;
            visual.StartAnimation(&s("Translation.Y"), &drift).or_else(|_| visual.SetOffset(v3(0.0, 0.0)))?;
            self.layer = Some(Layer { visual, sprite, surface, lives: vec![], w: 0.0 });
        }
        let scale = self.scale;
        let Some(layer) = self.layer.as_mut() else { return Ok(()) };
        if layer.w != scene.w {
            // Content stays centred while the body around it grows.
            let e = gfx.compositor.CreateExpressionAnimationWithExpression(&s(&format!("(p.w - {}) / 2", scene.w)))?;
            e.SetReferenceParameter(&s("p"), &self.props)?;
            layer.visual.StartAnimation(&s("Offset.X"), &e)?;
            layer.w = scene.w;
        }
        gfx.resize(&mut layer.surface, pw, ph)?;
        layer.sprite.SetSize(v2(pw as f32 / scale, ph as f32 / scale))?;
        gfx.draw(&layer.surface, scale, |dc| paint(gfx, dc, &scene.items))?;
        sync_lives(&gfx.compositor, layer, &scene.live)
    }

    /// Takes away layers that have finished fading.
    fn sweep(&mut self, clock: f64) -> Result<()> {
        let content = &self.content;
        self.leaving.retain(|(gone, v)| {
            let done = clock >= *gone;
            if done && let Ok(children) = content.Children() {
                let _ = children.Remove(v);
            }
            !done
        });
        Ok(())
    }

    pub fn island(&self) -> &ContainerVisual {
        &self.island
    }
}

fn soft_brush(gfx: &Gfx, reach: f32, color: Color) -> Result<CompositionNineGridBrush> {
    use windows::Win32::Graphics::Direct2D::Common::*;
    use windows::Win32::Graphics::Direct2D::*;
    use windows::Win32::Graphics::Dxgi::Common::DXGI_FORMAT_B8G8R8A8_UNORM;
    let soft = soft_square(SOFT_CORNER, reach);
    let size = soft.size as u32;
    let [r, g, b, a] = color.bytes().map(u32::from);
    let data: Vec<u8> = soft
        .alpha
        .iter()
        .flat_map(|&m| {
            let m = m as u32 * a / 255;
            [b * m / 255, g * m / 255, r * m / 255, m].map(|v| v as u8)
        })
        .collect();
    let surface = gfx.surface(size as i32, size as i32)?;
    gfx.draw(&surface, 1.0, |dc| unsafe {
        let props = D2D1_BITMAP_PROPERTIES1 {
            pixelFormat: D2D1_PIXEL_FORMAT { format: DXGI_FORMAT_B8G8R8A8_UNORM, alphaMode: D2D1_ALPHA_MODE_PREMULTIPLIED },
            dpiX: 96.0,
            dpiY: 96.0,
            ..Default::default()
        };
        let bitmap = dc.CreateBitmap(D2D_SIZE_U { width: size, height: size }, Some(data.as_ptr().cast()), size * 4, &props)?;
        dc.DrawBitmap(&bitmap, None, 1.0, D2D1_INTERPOLATION_MODE_NEAREST_NEIGHBOR, None, None);
        Ok(())
    })?;
    surface.brush.SetStretch(CompositionStretch::Fill)?;
    let grid = gfx.compositor.CreateNineGridBrush()?;
    grid.SetInsets(soft.inset as f32)?;
    grid.SetSource(&surface.brush)?;
    Ok(grid)
}

fn ease_out(c: &Compositor) -> Result<CubicBezierEasingFunction> {
    c.CreateCubicBezierEasingFunction(v2(0.16, 1.0), v2(0.3, 1.0))
}

pub fn fade(v: &Visual, to: f32, over: f32, after: f32) -> Result<()> {
    let c = v.Compositor()?;
    let a = c.CreateScalarKeyFrameAnimation()?;
    a.InsertKeyFrameWithEasingFunction(1.0, to, &c.CreateCubicBezierEasingFunction(v2(0.3, 0.0), v2(0.2, 1.0))?)?;
    a.SetDuration(seconds(over.max(0.01)))?;
    a.SetDelayTime(seconds(after))?;
    v.StartAnimation(&s("Opacity"), &a)
}

fn sync_lives(c: &Compositor, layer: &mut Layer, wanted: &[Live]) -> Result<()> {
    if layer.lives.len() == wanted.len() && layer.lives.iter().zip(wanted).all(|((a, _), b)| a == b) {
        return Ok(());
    }
    let children = layer.visual.Children()?;
    for (_, v) in layer.lives.drain(..) {
        children.Remove(&v)?;
    }
    for live in wanted {
        let v = make_live(c, live)?;
        children.InsertAtTop(&v)?;
        layer.lives.push((live.clone(), v));
    }
    Ok(())
}

fn placed(v: &Visual, r: Rect) -> Result<()> {
    v.SetOffset(v3(r.x, r.y))?;
    v.SetSize(v2(r.w, r.h))
}

fn make_live(c: &Compositor, live: &Live) -> Result<Visual> {
    match live {
        Live::Wave { rect, color, playing } => {
            let v = c.CreateShapeVisual()?;
            placed(&v.cast()?, *rect)?;
            let brush = c.CreateColorBrushWithColor(ui_color(*color))?;
            const BARS: [(f32, [f32; 4]); 4] =
                [(0.82, [0.35, 0.9, 0.5, 0.35]), (0.66, [0.8, 0.4, 1.0, 0.8]), (0.94, [0.5, 1.0, 0.35, 0.5]), (0.74, [0.3, 0.65, 0.9, 0.3])];
            let thick = (rect.w / 7.0).min(3.0);
            for (i, (period, beat)) in BARS.into_iter().enumerate() {
                let x = thick / 2.0 + i as f32 * (rect.w - thick) / 3.0;
                let reach = (rect.h - thick) / 2.0;
                let ends = |level: f32| (v2(x, rect.h / 2.0 - reach * level), v2(x, rect.h / 2.0 + reach * level));
                let line = c.CreateLineGeometry()?;
                let (top, bottom) = ends(if *playing { beat[0] } else { 0.08 });
                line.SetStart(top)?;
                line.SetEnd(bottom)?;
                if *playing {
                    for (name, upper) in [("Start", true), ("End", false)] {
                        let a = c.CreateVector2KeyFrameAnimation()?;
                        let soft = c.CreateCubicBezierEasingFunction(v2(0.4, 0.0), v2(0.6, 1.0))?;
                        for (k, level) in beat.iter().enumerate() {
                            let (t, b) = ends(*level);
                            a.InsertKeyFrameWithEasingFunction(k as f32 / 3.0, if upper { t } else { b }, &soft)?;
                        }
                        a.SetDuration(seconds(period))?;
                        a.SetIterationBehavior(AnimationIterationBehavior::Forever)?;
                        line.StartAnimation(&s(name), &a)?;
                    }
                }
                let shape = c.CreateSpriteShapeWithGeometry(&line)?;
                shape.SetStrokeBrush(&brush)?;
                shape.SetStrokeThickness(thick)?;
                shape.SetStrokeStartCap(CompositionStrokeCap::Round)?;
                shape.SetStrokeEndCap(CompositionStrokeCap::Round)?;
                v.Shapes()?.Append(&shape)?;
            }
            v.cast()
        }
        Live::Progress { rect, color, track, from, seconds: over } => {
            let v = c.CreateShapeVisual()?;
            placed(&v.cast()?, *rect)?;
            let corner = v2(rect.h / 2.0, rect.h / 2.0);
            let bar = |w: f32, color: Color| -> Result<CompositionRoundedRectangleGeometry> {
                let g = c.CreateRoundedRectangleGeometry()?;
                g.SetCornerRadius(corner)?;
                g.SetSize(v2(w, rect.h))?;
                let shape = c.CreateSpriteShapeWithGeometry(&g)?;
                shape.SetFillBrush(&c.CreateColorBrushWithColor(ui_color(color))?)?;
                v.Shapes()?.Append(&shape)?;
                Ok(g)
            };
            bar(rect.w, *track)?;
            let start = (rect.w * from.clamp(0.0, 1.0)).max(rect.h);
            let fill = bar(start, *color)?;
            if *over > 0.05 {
                let a = c.CreateScalarKeyFrameAnimation()?;
                a.InsertKeyFrame(0.0, start)?;
                a.InsertKeyFrameWithEasingFunction(1.0, rect.w, &c.CreateLinearEasingFunction()?)?;
                a.SetDuration(seconds(*over))?;
                fill.StartAnimation(&s("Size.X"), &a)?;
            }
            v.cast()
        }
        Live::Pulse { rect, color } => {
            let v = c.CreateShapeVisual()?;
            placed(&v.cast()?, *rect)?;
            let g = c.CreateRoundedRectangleGeometry()?;
            g.SetCornerRadius(v2(rect.h / 2.0, rect.h / 2.0))?;
            g.SetSize(v2(rect.w, rect.h))?;
            let shape = c.CreateSpriteShapeWithGeometry(&g)?;
            shape.SetFillBrush(&c.CreateColorBrushWithColor(ui_color(*color))?)?;
            v.Shapes()?.Append(&shape)?;
            let a = c.CreateScalarKeyFrameAnimation()?;
            a.InsertKeyFrame(0.0, 1.0)?;
            a.InsertKeyFrame(0.5, 0.35)?;
            a.InsertKeyFrame(1.0, 1.0)?;
            a.SetDuration(seconds(1.8))?;
            a.SetIterationBehavior(AnimationIterationBehavior::Forever)?;
            v.StartAnimation(&s("Opacity"), &a)?;
            v.cast()
        }
    }
}
