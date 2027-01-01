// Living light: one light that lives in the island and shows what the Mac is
// doing. Plug in and it runs from the charger side, along the edge of the
// screen, into the island. Unplug and it runs back out. On wake or unlock the
// dark clears in one of three ways (`WakeStyle`).
//
// Rules it keeps:
//  • Nothing runs between reactions. The window, its layers and the display
//    link exist only while something is on screen.
//  • Clicks pass straight through, it never takes focus, and each reaction is
//    over in under a second and a half.
//  • Only strips along the edges are drawn for power. Waking needs the whole
//    screen, so it's drawn at one pixel per point.
//  • Reduce Motion gets a soft glow round the island instead. Low Power Mode
//    doesn't: many Macs use it whenever they're on battery, and each reaction
//    is about a second of light GPU work.
//  • A black cover goes up while the display is off or locked, so the desktop never
//    flashes first. If anything goes wrong it comes down (see `failsafe`).

import AppKit
import IOKit
import IOKit.pwr_mgt
import Metal
import QuartzCore
import SwiftUI

extension P {
    static var livingLight: Bool { bool("livingLight", true) }
    static var livingLightPower: Bool { livingLight && bool("livingLightPower", true) }
    /// Power reactions over the lock screen.
    static var livingLightLocked: Bool { livingLightPower && bool("livingLightLocked", true) }
    /// Lighting a dark screen to show them. Off unless asked for: it turns the screen on, and off again.
    static var livingLightDark: Bool { livingLightLocked && bool("livingLightDark", false) }
    static var livingLightWake: Bool { livingLight && bool("livingLightWake", true) }
    static var livingLightCopies: Bool { livingLight && bool("livingLightCopies", true) }
    static var livingLightMoments: Bool { livingLight && bool("livingLightMoments", true) }
    /// A `WakeStyle`, or "rotate" to take turns.
    static var wakeStyle: String { UserDefaults.standard.string(forKey: "wakeStyle") ?? WakeStyle.silk.rawValue }
}

// MARK: - Charger side

enum ChargerSide: Float {
    case left = 0, right = 1
    /// Not sure which side: the light comes up both.
    case both = 2

    /// MacBooks whose ports are all on the left.
    static func portsOnlyOnLeft(model: String) -> Bool {
        model.hasPrefix("MacBookAir")
            || ["MacBookPro17,1", "Mac14,7",                                          // 13-inch MacBook Pro
                "Mac14,2", "Mac14,15", "Mac15,12", "Mac15,13", "Mac16,12", "Mac16,13"] // MacBook Air
                .contains(model)
    }

    static func current(on display: CGDirectDisplayID) -> ChargerSide {
        guard CGDisplayIsBuiltin(display) != 0 else { return .both }
        return portsOnlyOnLeft(model: model) || magSafeConnected ? .left : .both
    }

    private static let model: String = {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        guard size > 0 else { return "" }
        var buf = [CChar](repeating: 0, count: size)
        sysctlbyname("hw.model", &buf, &size, nil, 0)
        return String(cString: buf)
    }()

    /// MagSafe is on the left of every MacBook that has it.
    private static var magSafeConnected: Bool {
        for cls in ["AppleTCControllerType10", "AppleTCControllerType11", "AppleHPMInterfaceType10", "AppleHPMInterfaceType11"] {
            var it: io_iterator_t = 0
            guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(cls), &it) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(it) }
            while case let s = IOIteratorNext(it), s != 0 {
                defer { IOObjectRelease(s) }
                func prop(_ k: String) -> Any? { IORegistryEntryCreateCFProperty(s, k as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
                if (prop("PortTypeDescription") as? String)?.contains("MagSafe") == true, prop("ConnectionActive") as? Bool == true { return true }
            }
        }
        return false
    }
}

// MARK: - Drawing

/// Matches `U` in the shader: floats only, same order.
struct LightUniforms {
    var t: Float = 0
    var plug: Float = 0, plugA: Float = 0, tail: Float = 420   // head position along the edge, brightness, tail length
    var hit: Float = 0, hitA: Float = 0                        // the splash as it lands on the island
    var unplug: Float = 0, unplugA: Float = 0
    var wake: Float = 1, wakeOn: Float = 0, style: Float = 0   // 0 = covers the screen, 1 = clear
    var halo: Float = 0, warm: Float = 0, cool: Float = 0
    var pillX: Float = 0, pillY: Float = 0, pillW: Float = 0, pillH: Float = 0, pillR: Float = 0
    var W: Float = 0, H: Float = 0, scale: Float = 1
    var ox: Float = 0, oy: Float = 0                           // where this layer sits on the screen
    var side: Float = 0
    var peak: Float = 1                                        // brightest value the display can show; 1 is white
}

final class LightRenderer: @unchecked Sendable {
    let device: MTLDevice
    let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState

    /// Half floats let the brightest parts go past white on displays that can.
    static let format = MTLPixelFormat.rgba16Float

    init?(format: MTLPixelFormat = LightRenderer.format) {
        // Prefer the low-power GPU so Intel Macs with two don't switch for this.
        guard let d = MTLCopyAllDevices().first(where: \.isLowPower) ?? MTLCreateSystemDefaultDevice(),
              let q = d.makeCommandQueue(),
              let lib = try? d.makeLibrary(source: Self.source, options: nil) else { return nil }
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = lib.makeFunction(name: "lightVertex")
        desc.fragmentFunction = lib.makeFunction(name: "lightFragment")
        desc.colorAttachments[0].pixelFormat = format
        guard let p = try? d.makeRenderPipelineState(descriptor: desc) else { return nil }
        device = d; queue = q; pipeline = p
    }

    func encode(_ u: LightUniforms, into texture: MTLTexture, _ buffer: MTLCommandBuffer) {
        var u = u
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .dontCare      // every pixel is written
        pass.colorAttachments[0].storeAction = .store
        guard let e = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        e.setRenderPipelineState(pipeline)
        e.setFragmentBytes(&u, length: MemoryLayout<LightUniforms>.stride, index: 0)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        e.endEncoding()
    }

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct U { float t,plug,plugA,tail,hit,hitA,unplug,unplugA,wake,wakeOn,style,halo,warm,cool,pillX,pillY,pillW,pillH,pillR,W,H,scale,ox,oy,side,peak; };
    struct V { float4 p [[position]]; };
    vertex V lightVertex(uint i [[vertex_id]]) { float2 q=float2((i<<1)&2,i&2); return { float4(q*2-1,0,1) }; }

    constant float3 mint=float3(0.36,0.98,0.68), pearl=float3(0.96,0.99,1.0), sky=float3(0.42,0.70,1.0), amber=float3(1.0,0.60,0.20);

    static float hash(float n){ return fract(sin(n)*43758.5453); }
    static float n1(float x){ float i=floor(x), f=fract(x); f=f*f*(3-2*f); return mix(hash(i),hash(i+1),f); }
    static float box(float2 p, float2 b, float r){ float2 q=abs(p)-b+r; return length(max(q,0.0))+min(max(q.x,q.y),0.0)-r; }
    static float glow(float d, float w){ return exp(-abs(d)/w); }
    static float3 film(float x){ return mix(pearl, 0.5+0.5*cos(6.2832*(x+float3(0.0,0.33,0.62))), 0.72); }   // soap-bubble colours

    // Distance from the screen edge (x) and along it (y): up the side, round the corner, along the top.
    static float2 rail(float2 p, float H){
      const float r=26; float a=H-r;
      if(p.x<r&&p.y<r){ float2 v=float2(r)-p; return float2(r-length(v), a+atan2(v.y,v.x)*r); }
      float d=min(p.x,p.y), k=smoothstep(-1.0-d,1.0+d,p.x-p.y);                                   // soft join, or the glow shows a seam
      return float2(d,mix(H-p.y,a+1.5708*r+(p.x-r),k)); }

    // Specks thrown off as the head passes, drifting in from the edge as they die.
    static float specks(float2 ds, float along, float life, float drift, float seed){
      float sum=0;
      for(int k=-1;k<=1;k++){
        float id=floor(ds.y/19.0)+k, h=hash(id*1.7+seed), h2=hash(id*3.1+seed+4.0);
        float at=(id+h)*19.0, age=(along+(ds.y-at)*sign(drift))/life;
        if(h2<0.42||age<0||age>1) continue;
        float2 q=float2(ds.x-(5.0+h*10.0+age*(26.0+58.0*h2)), ds.y-at+age*abs(drift)*(h-0.3));
        float r=0.8+1.1*h; sum+=exp(-dot(q,q)/(r*r))*(1-age)*(1-age)*(0.6+0.4*sin(age*30+h*40)); }
      return sum; }

    // A bright head with three braided threads behind it. `along` above 0 is behind the head.
    static float3 current(float2 ds, float along, float tail, float t, float peak, bool warm){
      float b=max(along,0.0), k=b/tail, body=exp(-k), open=smoothstep(0.0,90.0,b);
      float ahead = along<0 ? exp(-along*along/90.0) : 1.0;
      float bow=smoothstep(-14.0,60.0,along-ds.x*1.1);                                            // glow further in trails further back
      float threads=0;
      for(int i=0;i<3;i++){
        float f=i, off=2.5+f*5.0*open+(2.0+3.2*f)*open*sin(ds.y*(0.041-0.009*f)-t*(15+5*f)+f*2.1);
        float w=0.9+0.35*f; float d=ds.x-off; threads+=(exp(-d*d/(w*w))+0.22*exp(-abs(d)/5.0))*(1.0-0.24*f); }
      float flow=0.55+0.9*n1(ds.y*0.021+t*6.0)*n1(ds.y*0.057-t*4.0+9.0);
      float2 hd=float2(ds.x-2.0,along*(along>0?0.16:0.6)); float r2=dot(hd,hd);
      float head=exp(-r2/26.0)*1.5+exp(-sqrt(r2)/13.0)*0.55;
      float3 near=warm?float3(1.0,0.72,0.34):mint, mid=warm?float3(1.0,0.42,0.14):float3(0.08,0.80,0.86), far=warm?float3(0.80,0.12,0.16):float3(0.36,0.34,1.0);
      float3 c=mix(near,mid,smoothstep(0.05,0.7,k)); c=mix(c,far,smoothstep(0.6,2.0,k+ds.x*0.008));
      float3 L=c*body*(ahead*threads*0.95+bow*flow*(0.62*exp(-ds.x/14.0)+0.26*exp(-ds.x/42.0)));
      L+=pearl*body*ahead*exp(-ds.x/1.5)*0.7*exp(-k*1.5);
      return L+mix(near,pearl,0.8)*head*peak; }

    // Wake: silk that hangs over the screen, then is drawn up through the island.
    static float4 silk(float2 q, constant U& u, float g){
      float H=u.H, live=smoothstep(0.0,0.10,g), a=mix(H*2.4,H*0.04,smoothstep(0.0,0.8,g));      // the folds' vanishing point sinks into the island
      float2 v=float2(q.x,q.y+a); float len=length(v)-a, s=atan2(v.x,v.y)*(a+H*0.5)/H;
      float reach=length(float2(max(u.pillX,u.W-u.pillX),H+a))-a;
      float lag=(n1(s*5.0+3.0)-0.5)*0.17*sin(3.1416*g);
      float phi=s*30.0+4.0*n1(s*7.0+u.t*0.5)+u.t*1.6+len*0.0022;
      float f1=sin(phi), f2=sin(phi*2.31+1.3+u.t);
      float hem=(reach+90.0)*(1.0-saturate(g+lag))+(f1*17.0+f2*6.0)*(1.0-g*0.7)*live;
      float d=hem-len, over=smoothstep(-1.2,1.2,d);
      float lit=0.5+0.5*cos(phi-0.9)+0.18*cos(phi*2.31+0.4), sat=pow(max(0.0,cos(phi*0.5+0.35+len*0.0014)),42.0);
      float up=exp(-max(d,0.0)/(H*0.30));
      float3 cloth=float3(0.010,0.014,0.030)+lit*lit*mix(float3(0.030,0.042,0.090),float3(0.16,0.22,0.42),up)*0.85;
      cloth+=sat*(0.10+0.55*up)*film(s*0.9+len*0.0011+u.t*0.25);
      float thin=(0.10+0.34*up)*saturate(lit)*live, gone=smoothstep(1.0,0.90,g);
      float3 L=cloth*over*live;
      float3 hd=abs(d+float3(-1.6,0.0,1.6));                                                      // the hem splits light a little
      L+=(exp(-hd/1.7)*1.25*u.peak+exp(-hd/9.0)*0.42*film(s*1.3-u.t*0.5)+exp(-hd/42.0)*0.20*sky)*live;
      float under=max(-d,0.0), ray=pow(0.5+0.5*sin(phi*0.5+1.0),3.0);
      L+=(1-over)*exp(-under/120.0)*ray*0.20*mix(sky,pearl,0.4)*live;
      float gi=floor(s*70.0), gx=(fract(s*70.0)-0.5)*(len+a)/70.0*H/(a+H*0.5), tw=pow(hash(gi*2.3+floor(u.t*14.0)),7.0);
      L+=pearl*tw*(exp(-abs(d)/1.5-abs(gx)/9.0)+exp(-abs(gx)/1.0-abs(d)/16.0))*1.1*u.peak*live;
      return float4(L*gone,over*(1.0-thin)*gone); }

    // Wake: a drop lands on the island and the ring clears the dark.
    static float4 ripple(float2 q, constant U& u, float g){
      float2 far=float2(max(u.pillX,u.W-u.pillX),u.H); float d=max(box(q,float2(u.pillW,u.pillH)*0.5,u.pillR),0.0);
      float an=atan2(q.x,q.y+20.0), live=smoothstep(0.0,0.05,g);
      float R=-8.0+(length(far)+150.0)*g+((n1(an*2.6+5.0+u.t)-0.5)*70.0+(n1(an*8.0-u.t*2.0+30.0)-0.5)*16.0)*smoothstep(0.0,0.35,g);
      float x=d-R, w=max(-x,0.0), o=max(x,0.0), over=smoothstep(-1.2,1.2,x), in1=1.0-over, fade=1.0-smoothstep(0.80,1.0,g);
      float wave=cos(w/mix(9.0,19.0,g)), env=exp(-w/mix(60.0,150.0,g));
      float3 rim=film(w*0.010+an*0.35-u.t*0.5);
      float3 xd=abs(x+float3(-2.2,0.0,2.2)); float3 L=exp(-xd/2.0)*1.3*u.peak;
      L+=in1*(exp(-w/15.0)*0.75*rim+pow(max(wave,0.0),5.0)*env*0.50*rim);
      L+=over*(exp(-o/16.0)*0.55*rim+exp(-o/95.0)*0.24*float3(0.22,0.42,1.0));
      float c=n1(an*22.0+u.t*3.0)*n1(o*0.03-u.t*5.0+an*4.0); L+=over*c*c*exp(-o/170.0)*0.32*sky;
      float shade=in1*pow(max(-wave,0.0),2.0)*env*0.42;
      return float4(L*live*fade,max(over,shade*fade)); }

    // Wake: first light over a horizon, with the desktop as the world below.
    static float4 sunrise(float2 p, constant U& u, float g){
      float R=u.W*1.35, hw=max(u.pillX,u.W-u.pillX), sag=R-sqrt(R*R-hw*hw), top=mix(u.H+90.0,-sag-90.0,g);
      float live=smoothstep(0.0,0.10,g), a=length(p-float2(u.pillX,top+R))-R, dx=p.x-u.pillX, o=max(a,0.0), in1=smoothstep(1.2,-1.2,a);
      float sun=exp(-dx*dx/(u.W*u.W*0.035)), wide=exp(-abs(dx)/(u.W*0.42)), rise=smoothstep(0.06,0.40,g), fade=1.0-smoothstep(0.88,1.0,g);
      float3 low=mix(sky,float3(1.0,0.66,0.34),sun*rise), deep=mix(float3(0.07,0.20,0.85),float3(0.85,0.24,0.34),sun*rise*0.75);
      float3 L=(1-in1)*wide*(exp(-o/2.2)*1.1*pearl*mix(1.0,u.peak,sun)+exp(-o/15.0)*0.80*low+exp(-o/58.0)*0.50*deep+exp(-o/190.0)*0.20*deep);
      float w=max(-a,0.0); L+=in1*wide*(exp(-w/2.0)*0.9*pearl+exp(-w/26.0)*0.30*low+exp(-w/120.0)*0.10*low);
      float2 sp=float2(dx,p.y-top+3.0); float sr=length(sp);
      L+=rise*(exp(-sr/20.0)*1.5*u.peak+exp(-sr/85.0)*0.55)*float3(1.0,0.90,0.74);
      L+=rise*exp(-abs(sp.y)/1.4)*exp(-abs(dx)/210.0)*0.75*float3(1.0,0.86,0.72);
      float an=atan2(sp.x,-sp.y); L+=rise*(1-in1)*exp(-sr/230.0)*pow(n1(an*9.0+u.t*0.8+20.0),3.0)*0.55*float3(1.0,0.74,0.50);
      float2 cell=floor(p/38.0), f=fract(p/38.0)-0.5; float h=hash(cell.x*17.3+cell.y*59.1);
      if(h>0.62){ float2 j=float2(hash(h*91.0),hash(h*47.0))*0.7-0.35; float r=length((f-j)*38.0);
        L+=(1-in1)*exp(-r*r/(0.5+h))*(h-0.55)*2.0*(0.7+0.3*sin(u.t*12+h*90))*smoothstep(40.0,200.0,o)*pearl; }
      return float4(L*live*fade,1.0-in1); }

    fragment float4 lightFragment(V in [[stage_in]], constant U& u [[buffer(0)]]) {
      float2 p=in.p.xy/u.scale+float2(u.ox,u.oy), q=p-float2(u.pillX,u.pillY+u.pillH*0.5);
      float3 L=float3(0); float dark=0;
      if(u.wakeOn>0){ float4 w=u.style<0.5?silk(q,u,u.wake):u.style<1.5?ripple(q,u,u.wake):sunrise(p,u,u.wake); L=w.rgb; dark=w.a; }
      else {
        float2 e=p; if(u.side>1.5) e.x=min(p.x,u.W-p.x); else if(u.side>0.5) e.x=u.W-p.x;
        // Glow has to be gone by the inner edge of the strips it's drawn in.
        float2 ds=rail(e,u.H); float edge=smoothstep(108.0,55.0,ds.x);
        if(u.plugA>0){ float b=u.plug-ds.y; L+=(current(ds,b,u.tail,u.t,u.peak,false)+specks(ds,b+max(u.t-0.5,0.0)*900.0,620,40,1.0)*mix(mint,pearl,0.5)*1.3)*u.plugA*edge; }
        if(u.unplugA>0){ float b=ds.y-u.unplug; L+=current(ds,b,u.tail,u.t,1.0,true)*u.unplugA*0.9*edge; }
        if(u.unplug>0&&u.warm>0){ float b=ds.y-u.unplug; b+=max(u.t-0.5,0.0)*2200.0; float s=specks(ds,b,2300,-60,7.0); L+=s*1.7*mix(amber,float3(1.0,0.25,0.10),saturate(b/1500.0))*u.warm*edge; }
      }
      if(u.halo>0||u.hitA>0){
        float d=max(box(q,float2(u.pillW,u.pillH)*0.5,u.pillR),0.0), low=smoothstep(108.0,55.0,p.y), an=atan2(q.x,q.y+u.pillH);
        float3 tone=mix(mix(mint,float3(0.20,0.72,1.0),saturate(d/34.0)),amber,saturate(u.warm)); tone=mix(tone,float3(0.14,0.42,1.0),saturate(u.cool));
        L+=(0.85*exp(-d/2.4)*mix(tone,pearl,0.45)+(0.42*exp(-d/13.0)+0.14*exp(-d/36.0))*tone*(0.75+0.5*n1(an*4.0+u.t*3.0)))*u.halo*low;
        if(u.hitA>0){ float R=66.0*u.hit, k=u.hitA*low; float3 dd=abs(d-R+float3(-0.6,0.0,0.6));
          L+=(exp(-dd/1.8)*0.85+exp(-dd/9.0)*0.30*tone+exp(-abs(d-R*0.55)/3.0)*0.35*tone)*k;
          float c=(an+3.2)*7.0, id=floor(c), h=hash(id*5.1); float2 dr=float2((fract(c)-0.5)*(d+30.0)/7.0,d-R*(0.7+0.75*h));
          L+=mix(tone,pearl,0.6)*exp(-dot(dr,dr)/3.0)*step(0.35,h)*1.4*k; } }
      L=min(max(L,0.0),u.peak);
      // A little noise hides banding in the soft glow.
      float n=(hash(dot(in.p.xy,float2(12.9898,78.233)))-0.5)/255.0; float m=max(L.r,max(L.g,L.b)); if(m>0.004) L=max(L+n,0.0);
      return float4(L,max(dark,saturate(m*0.8))); }
    """
}

// MARK: - Timing

/// How the desktop comes back on wake or unlock.
enum WakeStyle: String, CaseIterable {
    case silk, ripple, sunrise
    var name: String { switch self { case .silk: "Silk"; case .ripple: "Ripple"; case .sunrise: "Sunrise" } }
    var index: Float { Float(Self.allCases.firstIndex(of: self)!) }
}

/// What each reaction looks like at a moment in time. No state, so tests can
/// step through it.
enum LightScore {
    enum Reaction: Equatable {
        case plugIn, unplug, wake(WakeStyle), glow(warm: Bool), pulse(Pulse)
        enum Pulse { case copy, undo, shelf }
        var isWake: Bool { if case .wake = self { true } else { false } }
    }

    /// When the light reaches the island and the battery should appear.
    static let arrival = 0.5

    static func duration(_ r: Reaction) -> Double {
        switch r {
        case .plugIn: 1.45
        case .unplug: 0.9
        case .wake(.silk): 1.25
        case .wake(.ripple): 1.15
        case .wake(.sunrise): 1.35
        case .glow: 0.9
        case .pulse: 0.75
        }
    }

    /// How far the light travels: up the side, round the corner, to the island.
    static func railLength(_ u: LightUniforms) -> Float {
        let toIsland = u.side == ChargerSide.right.rawValue ? u.W - u.pillX : u.pillX
        return u.H - 26 + 1.5708 * 26 + max(0, toIsland - u.pillW / 2 - 26)
    }

    static func ramp(_ a: Double, _ b: Double, _ x: Double) -> Float {
        let k = min(max((x - a) / (b - a), 0), 1); return Float(k * k * (3 - 2 * k))
    }

    static func apply(_ r: Reaction, at t: Double, to u: inout LightUniforms) {
        u.t = Float(t)
        switch r {
        case .plugIn:
            // Gathers speed, as if the island is pulling it in, then the tail follows it through.
            u.plug = railLength(u) * Float(pow(min(t / arrival, 1), 1.5))
            u.tail = 420 - 360 * ramp(arrival - 0.05, arrival + 0.3, t)
            u.plugA = ramp(0, 0.06, t) * (1 - ramp(arrival + 0.05, arrival + 0.4, t))
            let k = min(max((t - arrival) / 0.6, 0), 1)
            u.hit = Float(1 - pow(1 - k, 2.6))
            u.hitA = t < arrival ? 0 : Float(pow(1 - k, 1.6))
            u.halo = ramp(arrival - 0.04, arrival + 0.08, t) * (1 - ramp(0.85, 1.42, t))
        case .unplug:
            let k = min(t / 0.5, 1)
            u.unplug = railLength(u) * Float(1 - pow(k, 1.7) * 0.99)
            u.tail = 190
            u.unplugA = ramp(0, 0.04, t) * (1 - ramp(0.4, 0.6, t))
            u.warm = 1 - ramp(0.45, 0.88, t)
            u.halo = 0.7 * (1 - ramp(0, 0.28, t))
        case .wake(let style):
            u.wakeOn = 1; u.style = style.index
            let k = min(t / (duration(r) - 0.2), 1)
            switch style {
            case .silk: u.wake = Float(1 - pow(1 - k, 2.3))
            case .ripple: u.wake = Float(0.35 * k + 0.65 * k * k * (3 - 2 * k))
            case .sunrise: u.wake = Float(1 - pow(1 - pow(k, 1.25), 1.9))
            }
            // The island catches the last of the silk, throws the ripple, meets the sun.
            let peak = style == .ripple ? 0.06 : duration(r) - 0.36
            u.halo = ramp(peak - 0.05, peak + 0.08, t) * (1 - ramp(peak + 0.08, peak + 0.34, t)) * 0.9
        case .glow(let warm):
            u.warm = warm ? 1 : 0
            u.halo = ramp(0, 0.3, t) * (1 - ramp(0.4, 0.88, t)) * 0.8
        case .pulse(let what):
            // Quieter than the rest: people copy all day.
            u.warm = what == .undo ? 1 : 0
            u.cool = what == .shelf ? 1 : 0
            u.halo = ramp(0, 0.18, t) * (1 - ramp(0.2, 0.72, t)) * 0.64
        }
    }
}

// MARK: - Window

private final class LightPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class LivingLight: NSObject {
    static let shared = LivingLight()
    /// Draws power reactions above the lock screen. It has its own window, so the
    /// black cover that `shared` keeps up under the lock screen is left alone.
    static let lock = LivingLight()

    private var space: LockSpace?
    private var waiting: DispatchWorkItem?
    /// The screen was off: draw on black, then turn it off again.
    private(set) var dim = false
    private var dimmedAt = Date.distantPast
    private var litAt = Date.distantPast

    private var renderer: LightRenderer?
    private var preparing = false
    private var panel: LightPanel?
    private var strips: [CAMetalLayer] = []
    private var link: CADisplayLink?
    private var started: CFTimeInterval?
    private var reaction: LightScore.Reaction?
    private var base = LightUniforms()
    private(set) var coveredAt: Date?
    /// Frames drawn in the last reaction, for tests and debug snapshots.
    private(set) var frames = 0
    private var run = 0
    private var onArrival: (@MainActor () -> Void)?
    private var pendingPreview: (@MainActor () -> Void)?
    private var awake: NSObjectProtocol?
    private var lastPulse = Date.distantPast
    private var startWidth: Float = 0

    static let stripDepth: CGFloat = 112

    static var gentle: Bool { Motion.reduceMotion }

    /// Compiles the shader off the main thread so the first reaction is instant.
    func prepare() { if P.livingLight { makeRenderer() } }

    /// A preview plays even with the light off, when nothing was prepared at launch.
    private func whenReady(_ play: @escaping @MainActor () -> Void) {
        if renderer != nil { return play() }
        pendingPreview = play
        makeRenderer()
    }

    private func makeRenderer() {
        guard renderer == nil, !preparing else { return }
        preparing = true
        DispatchQueue.global(qos: .utility).async {
            let r = LightRenderer()
            DispatchQueue.main.async { MainActor.assumeIsolated {
                let light = LivingLight.shared
                light.renderer = r; light.preparing = false
                if r != nil { light.pendingPreview?() }
                light.pendingPreview = nil
            } }
        }
    }

    // MARK: reactions

    /// Shows the charger going in or out. `showBattery` runs as the light
    /// reaches the island, or right away when there's no light to wait for.
    func powerChanged(plugged: Bool, showBattery: @escaping @MainActor () -> Void) {
        let already = Self.lock.dim          // the charger moved again while the last light was on black
        Self.lock.cancelWait()
        if let c = IslandController.shared {
            let locked = LockCards.isLocked
            // macOS may light the screen for the charger before it tells anyone about it.
            let asleep = CGDisplayIsAsleep(IslandController.displayID(c.lightScreen)) != 0
            let dark = already || (P.livingLightDark && (asleep || Self.lock.litByCharger))
            if locked || dark || asleep {
                if P.livingLightLocked, dark || !asleep, !dark || !Self.lidClosed { Self.lock.playLocked(plugged: plugged, wake: dark) }
                else { Self.lock.finish() }                      // never leave the black up
                if !locked { showBattery() }
                return
            }
        }
        guard P.livingLightPower, let c = IslandController.shared, !c.quietForLight, coveredAt == nil else { showBattery(); return }
        let r: LightScore.Reaction = Self.gentle ? .glow(warm: !plugged) : (plugged ? .plugIn : .unplug)
        if play(r), r == .plugIn { onArrival = showBattery } else { showBattery() }
    }

    // MARK: over the lock screen

    private func cancelWait() { waiting?.cancel(); waiting = nil }

    /// Lights the screen if it's off, waits until it can be seen, then plays.
    private func playLocked(plugged: Bool, wake: Bool) {
        renderer = renderer ?? Self.shared.renderer
        guard renderer != nil else { Self.shared.prepare(); return }
        if wake, let c = IslandController.shared {
            // Black goes up while the screen is still off, so nothing else is seen when it lights.
            guard blackout(on: c.lightScreen) else { finish(); return }
            var id = IOPMAssertionID(0)
            IOPMAssertionDeclareUserActivity("Veylit charging light" as CFString, kIOPMUserActiveLocal, &id)
        }
        // A display that was off needs a moment to fade up before anything on it is seen.
        whenVisible(tries: 40, settle: wake ? 0.45 : 0) {
            let light = LivingLight.lock
            guard SystemModel.shared.plugged == plugged,
                  light.play(LivingLight.gentle ? .glow(warm: !plugged) : (plugged ? .plugIn : .unplug)) else { light.complete(); return }
        }
    }

    /// Runs `then` once the display is on and nothing else is being drawn; gives up after four seconds.
    private func whenVisible(tries: Int, settle: Double, _ then: @escaping @MainActor () -> Void) {
        guard tries > 0, let c = IslandController.shared else { finish(); return }
        let ready = CGDisplayIsAsleep(IslandController.displayID(c.lightScreen)) == 0 && (dim || LockCards.isLocked || Self.shared.isIdle)
        if ready && settle == 0 { waiting = nil; then(); return }
        let work = DispatchWorkItem {
            MainActor.assumeIsolated { LivingLight.lock.whenVisible(tries: tries - 1, settle: ready ? 0 : settle, then) }
        }
        waiting = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (ready ? settle : 0.1), execute: work)
    }

    func screenLit() { litAt = Date() }

    /// The screen came on a moment ago and nobody touched the Mac.
    private var litByCharger: Bool { Date().timeIntervalSince(litAt) < 1.5 && !Self.touched(since: litAt.addingTimeInterval(-1)) }

    static func touched(since: Date) -> Bool {
        let kinds: [CGEventType] = [.mouseMoved, .leftMouseDown, .rightMouseDown, .leftMouseDragged, .scrollWheel, .keyDown, .flagsChanged]
        let idle = kinds.map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }.min() ?? .infinity
        return idle < Date().timeIntervalSince(since)
    }

    /// Covers the screen in black, above the lock screen when there is one.
    func blackout(on screen: NSScreen) -> Bool {
        finish()
        let p = makePanel(on: screen)
        p.backgroundColor = .black
        p.level = .screenSaver
        dim = true; dimmedAt = Date()
        if LockCards.isLocked { return raise(p) }
        p.orderFrontRegardless()
        return true
    }

    /// The reaction has run its course.
    private func complete() { if dim { darken() } else { finish() } }

    /// Turns the screen off again, keeping it black until it is. If someone has
    /// started using the Mac meanwhile, the black comes away and the screen stays on.
    private func darken() {
        stopDrawing()
        guard !Self.touched(since: dimmedAt) else { finish(); return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset"); p.arguments = ["displaysleepnow"]
        guard (try? p.run()) != nil else { finish(); return }
        awaitDark(tries: 20)
    }

    private func awaitDark(tries: Int) {
        guard dim else { return }
        guard tries > 0, let c = IslandController.shared, !Self.touched(since: dimmedAt),
              CGDisplayIsAsleep(IslandController.displayID(c.lightScreen)) == 0 else { finish(); return }
        let work = DispatchWorkItem { MainActor.assumeIsolated { LivingLight.lock.awaitDark(tries: tries - 1) } }
        waiting = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: work)
    }

    private static var lidClosed: Bool {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return false }
        defer { IOObjectRelease(root) }
        return IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool ?? false
    }

    /// Moves the window above the lock screen. False if this macOS doesn't allow it.
    func raise(_ p: NSPanel) -> Bool {
        if space == nil { space = LockSpace() }
        guard let space else { return false }
        space.show(p)
        p.orderFrontRegardless()
        return space.holds(p)
    }

    /// A soft breath of light around the island: headphones connected, or the battery is low.
    func moment(warm: Bool) {
        guard P.livingLightMoments, let c = IslandController.shared, !c.quietForLight, coveredAt == nil, panel == nil, !LockCards.isLocked else { return }
        play(.glow(warm: warm))
    }

    /// One beat around the island. Call it before the island widens, so they grow together.
    func pulse(_ what: LightScore.Reaction.Pulse) {
        guard Date().timeIntervalSince(lastPulse) > 1, coveredAt == nil, panel == nil, !LockCards.isLocked else { return }
        if play(.pulse(what)) { lastPulse = Date() }
    }

    /// Puts the veil up while nobody can see the desktop.
    func cover() {
        guard P.livingLightWake, !Self.gentle, coveredAt == nil, renderer != nil,
              let c = IslandController.shared else { return }
        finish()
        makePanel(on: c.lightScreen).backgroundColor = .black
        panel?.orderFrontRegardless()
        coveredAt = Date()
    }

    /// Lifts it. Safe to call at any time.
    func uncover() {
        guard coveredAt != nil else { return }
        coveredAt = nil
        guard P.livingLightWake, !Self.gentle, play(.wake(nextWake())) else { finish(); return }
    }

    /// The veil must never outlive the lock screen, even if macOS skips a
    /// notification. Called on wake and whenever the pointer moves.
    func failsafe() {
        guard let since = coveredAt, Date().timeIntervalSince(since) > 1, !LockCards.isLocked else { return }
        // The touch that wakes the Mac arrives before the screen lights up;
        // lifting now would play the veil in the dark.
        if let c = IslandController.shared, CGDisplayIsAsleep(IslandController.displayID(c.lightScreen)) != 0 { return }
        uncover()
    }

    /// The chosen wake animation, or the next one round when they take turns.
    private func nextWake() -> WakeStyle {
        if let picked = WakeStyle(rawValue: P.wakeStyle) { return picked }
        let turn = UserDefaults.standard.integer(forKey: "wakeTurn")
        UserDefaults.standard.set((turn + 1) % WakeStyle.allCases.count, forKey: "wakeTurn")
        return WakeStyle.allCases[abs(turn) % WakeStyle.allCases.count]
    }

    func preview(_ reaction: LightScore.Reaction) { whenReady { LivingLight.shared.play(reaction) } }

    func previewPower() {
        if Self.gentle { return preview(.glow(warm: false)) }
        whenReady { LivingLight.shared.playPower() }
    }

    private func playPower() {
        guard play(.plugIn) else { return }
        let level = Double(SystemModel.shared.batteryLevel) / 100
        onArrival = { IslandModel.shared.showHUD(.battery, value: level, charging: true, seconds: 2) }
    }

    /// Dims the screen first, so it looks as it will on wake.
    func previewWake() { whenReady { LivingLight.shared.dimThenWake() } }

    private func dimThenWake() {
        guard !Self.gentle, coveredAt == nil, let c = IslandController.shared else { return }
        finish()
        let p = makePanel(on: c.lightScreen)
        p.backgroundColor = .black; p.alphaValue = 0
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.25; p.animator().alphaValue = 1 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            MainActor.assumeIsolated {
                let light = LivingLight.shared
                guard light.panel === p, light.coveredAt == nil else { return }
                p.alphaValue = 1
                let style = WakeStyle(rawValue: P.wakeStyle) ?? WakeStyle.allCases.randomElement()!   // leaves the turns as they were
                if !light.play(.wake(style)) { light.finish() }
            }
        }
    }

    // MARK: drawing

    @discardableResult
    func play(_ r: LightScore.Reaction) -> Bool {
        guard let renderer, let c = IslandController.shared else { prepare(); return false }
        let screen = c.lightScreen, size = screen.frame.size
        let reuse = r.isWake || dim ? panel : nil          // keep the cover up until the first frame is ready
        if reuse == nil { finish() } else { stopDrawing() }
        let p = reuse ?? makePanel(on: screen)
        p.setFrame(screen.frame, display: false)
        guard let root = p.contentView?.layer else { finish(); return false }

        // An idle menu bar app gets napped by macOS, which could hold back the first frames.
        awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical], reason: "Living light")
        let pill = c.lightPill
        base = LightUniforms()
        base.W = Float(size.width); base.H = Float(size.height)
        base.pillX = Float(pill.midX - screen.frame.minX); base.pillY = Float(screen.frame.maxY - pill.maxY)
        base.pillW = Float(pill.width); base.pillH = Float(pill.height); base.pillR = Float(min(IslandModel.shared.cornerRadius, pill.height / 2))
        startWidth = base.pillW
        base.side = ChargerSide.current(on: IslandController.displayID(screen)).rawValue

        base.peak = Float(pow(min(max(screen.maximumPotentialExtendedDynamicRangeColorComponentValue, 1), 3), 1 / 2.2))

        // Rects from the top left, in points.
        let d = Self.stripDepth, whole = CGRect(origin: .zero, size: size)
        let top = CGRect(x: 0, y: 0, width: size.width, height: d)
        let left = CGRect(x: 0, y: d, width: d, height: size.height - d)
        let right = CGRect(x: size.width - d, y: d, width: d, height: size.height - d)
        let rects: [CGRect]
        switch r {
        case .wake: rects = [whole]
        case .glow, .pulse: rects = [top]
        case .plugIn, .unplug: rects = [top] + (base.side != ChargerSide.right.rawValue ? [left] : []) + (base.side != ChargerSide.left.rawValue ? [right] : [])
        }
        let scale = r.isWake ? 1 : screen.backingScaleFactor
        CATransaction.begin(); CATransaction.setDisableActions(true)
        strips = rects.map { rect in
            let l = CAMetalLayer()
            l.device = renderer.device
            l.pixelFormat = LightRenderer.format
            l.colorspace = CGColorSpace(name: CGColorSpace.extendedDisplayP3)
            l.wantsExtendedDynamicRangeContent = base.peak > 1
            l.isOpaque = false
            l.framebufferOnly = true
            l.contentsScale = scale
            l.frame = CGRect(x: rect.minX, y: size.height - rect.maxY, width: rect.width, height: rect.height)
            l.drawableSize = CGSize(width: (rect.width * scale).rounded(), height: (rect.height * scale).rounded())
            root.addSublayer(l)
            return l
        }
        CATransaction.commit()

        reaction = r; started = nil; frames = 0
        if self === Self.lock, LockCards.isLocked {
            guard raise(p) else { finish(); return false }
        } else {
            p.orderFrontRegardless()
        }
        // The screen's own link keeps going for a window that isn't on an ordinary desktop.
        let dl = screen.displayLink(target: self, selector: #selector(tick(_:)))
        dl.add(to: .main, forMode: .common)
        link = dl
        // If the display never asks for frames, don't leave anything on screen.
        run += 1
        let mine = run
        DispatchQueue.main.asyncAfter(deadline: .now() + LightScore.duration(r) + 1) {
            MainActor.assumeIsolated { if self.run == mine, self.reaction != nil { self.complete() } }
        }
        return true
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard let r = reaction, let renderer else { finish(); return }
        let now = link.targetTimestamp
        let begin = started ?? now
        started = begin
        let t = now - begin
        guard t < LightScore.duration(r) else { complete(); return }
        if t >= LightScore.arrival, let arrived = onArrival { onArrival = nil; arrived() }
        // Follow the island as it opens, so the glow keeps to its edge.
        if let pill = IslandController.shared?.lightPill {
            if case .pulse = r {
                let grown = Self.gentle ? Double(LightScore.ramp(0, 0.18, t)) : Motion.morphSpring.value(target: 1, time: t)
                base.pillW = startWidth + (Float(pill.width) - startWidth) * Float(grown)
            } else {
                base.pillW += (Float(pill.width) - base.pillW) * 0.2
            }
            base.pillH += (Float(pill.height) - base.pillH) * 0.2
        }
        LightScore.apply(r, at: t, to: &base)
        if r.isWake, IslandController.shared?.fullscreenForLight == true { base.halo = 0 }   // no island to light up
        guard let buffer = renderer.queue.makeCommandBuffer() else { return }
        for layer in strips {
            guard let drawable = layer.nextDrawable() else { continue }
            var u = base
            u.scale = Float(layer.contentsScale)
            u.ox = Float(layer.frame.minX); u.oy = base.H - Float(layer.frame.maxY)
            renderer.encode(u, into: drawable.texture, buffer)
            buffer.present(drawable)
        }
        buffer.commit()
        frames += 1
        // The plain cover can go once a drawn veil is on screen in its place.
        if frames == 3, r.isWake { panel?.backgroundColor = .clear }
    }

    private func makePanel(on screen: NSScreen) -> LightPanel {
        let p = LightPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .statusBar                                  // over the menu bar, just under the island
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.ignoresMouseEvents = true
        p.hidesOnDeactivate = false
        if self === Self.lock { p.canBecomeVisibleWithoutLogin = true }
        p.isReleasedWhenClosed = false
        p.animationBehavior = .none
        p.setAccessibilityElement(false)
        p.contentView?.wantsLayer = true
        p.setFrame(screen.frame, display: false)
        panel = p
        return p
    }

    private func stopDrawing() {
        link?.invalidate(); link = nil
        if let awake { ProcessInfo.processInfo.endActivity(awake) }
        awake = nil
        // Cut short before the light arrived: still say what happened.
        if let arrived = onArrival { onArrival = nil; arrived() }
        strips.forEach { $0.removeFromSuperlayer() }; strips = []
        reaction = nil
    }

    /// Takes everything down. Nothing of this is left running.
    func finish() {
        stopDrawing()
        cancelWait(); dim = false
        coveredAt = nil
        panel?.orderOut(nil); panel = nil
        space?.hide()
    }

    var isIdle: Bool { panel == nil && link == nil && strips.isEmpty }
}

// MARK: - In the island

/// The light that poured in, filling the island to the battery level: two
/// layers of liquid out of step with each other, and a bright edge.
struct LiquidLevel: View {
    var level: Double
    @State private var shown = 0.0

    private var tint: (deep: Color, bright: Color) {
        level <= 0.2 ? (Color(red: 1, green: 0.42, blue: 0.18), Color(red: 1, green: 0.74, blue: 0.36))
                     : (Color(red: 0.10, green: 0.52, blue: 0.95), Color(red: 0.36, green: 0.98, blue: 0.68))
    }

    var body: some View {
        TimelineView(.animation(paused: LivingLight.gentle)) { ctx in
            let phase = ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 100)
            let front = LiquidShape(level: shown, phase: phase)
            ZStack {
                LiquidShape(level: shown, phase: phase * 0.8 + 2.4, swell: 1.7, lead: 5)
                    .fill(LinearGradient(colors: [tint.deep.opacity(0.10), tint.bright.opacity(0.22)], startPoint: .leading, endPoint: .trailing))
                front.fill(LinearGradient(stops: [.init(color: tint.deep.opacity(0.16), location: 0),
                                                  .init(color: tint.deep.opacity(0.34), location: max(0.01, shown * 0.55)),
                                                  .init(color: tint.bright.opacity(0.50), location: max(0.02, min(shown, 1)))],
                                          startPoint: .leading, endPoint: .trailing))
                LiquidShape(level: shown, phase: phase, edgeOnly: true)
                    .stroke(tint.bright.opacity(0.95), lineWidth: 1.2).shadow(color: tint.bright.opacity(0.8), radius: 4)
            }
        }
        .onAppear { withAnimation(LivingLight.gentle ? .easeOut(duration: 0.2) : .spring(response: 0.7, dampingFraction: 0.62)) { shown = level } }
        .onChange(of: level) { _, new in withAnimation(Motion.pick(Motion.morph)) { shown = new } }
        .accessibilityHidden(true)
    }
}

private struct LiquidShape: Shape {
    var level: Double
    var phase: Double
    var swell = 1.0
    var lead = 0.0
    var edgeOnly = false
    var animatableData: Double { get { level } set { level = newValue } }

    func path(in r: CGRect) -> Path {
        var p = Path()
        if !edgeOnly { p.move(to: r.origin) }
        for i in 0...12 {
            let y = Double(i) / 12
            let wave = (sin(y * 4 + phase * 5) * 1.6 + sin(y * 7 - phase * 3.4) * 0.8) * swell + lead
            let at = CGPoint(x: r.minX + max(0, r.width * level + wave), y: r.minY + r.height * y)
            if edgeOnly && i == 0 { p.move(to: at) } else { p.addLine(to: at) }
        }
        if !edgeOnly { p.addLine(to: CGPoint(x: r.minX, y: r.maxY)); p.closeSubpath() }
        return p
    }
}
