//! The volume and the outputs. Windows tells us when either changes; one thread sleeps until then.

use std::sync::mpsc::{Receiver, Sender, channel};

use veylit_core::world::{Audio, Output};
use windows::Win32::Devices::FunctionDiscovery::PKEY_Device_FriendlyName;
use windows::Win32::Foundation::PROPERTYKEY;
use windows::Win32::Media::Audio::Endpoints::{IAudioEndpointVolume, IAudioEndpointVolumeCallback, IAudioEndpointVolumeCallback_Impl};
use windows::Win32::Media::Audio::*;
use windows::Win32::System::Com::StructuredStorage::PropVariantToStringAlloc;
use windows::Win32::System::Com::{CLSCTX_ALL, CLSCTX_INPROC_SERVER, COINIT_MULTITHREADED, CoCreateInstance, CoInitializeEx, CoTaskMemFree, CoUninitialize, STGM_READ};
use windows::core::{BOOL, GUID, HRESULT, IUnknown, PCWSTR, PWSTR, Result, implement, interface};

use super::paths::OrLog;
use super::queue::send;

pub enum Ask {
    /// Changed by a key, the taskbar or an app; `true` when it was us.
    Volume { volume: f32, muted: bool, ours: bool },
    Outputs,
    Set(f32),
    Mute,
    Use(String),
    Stop,
}

/// Marks changes we made ourselves, so they aren't announced.
const OURS: GUID = GUID::from_u128(0x6b1f6f3c_51a5_4c1e_9d0a_76656c697401);

pub struct Sound(Sender<Ask>);

impl Sound {
    pub fn start() -> Self {
        let (to, from) = channel();
        let own = to.clone();
        std::thread::Builder::new()
            .name("sound".into())
            .stack_size(256 * 1024)
            .spawn(move || unsafe {
                if CoInitializeEx(None, COINIT_MULTITHREADED).is_ok() {
                    watch(own, from).or_log("sound");
                    CoUninitialize();
                }
            })
            .or_log("sound thread");
        Self(to)
    }
    pub fn ask(&self, what: Ask) {
        let _ = self.0.send(what);
    }
}

impl Drop for Sound {
    fn drop(&mut self) {
        self.ask(Ask::Stop);
    }
}

#[implement(IAudioEndpointVolumeCallback)]
struct OnVolume(Sender<Ask>);

impl IAudioEndpointVolumeCallback_Impl for OnVolume_Impl {
    fn OnNotify(&self, data: *mut AUDIO_VOLUME_NOTIFICATION_DATA) -> Result<()> {
        if let Some(d) = unsafe { data.as_ref() } {
            let _ = self.0.send(Ask::Volume { volume: d.fMasterVolume, muted: d.bMuted.as_bool(), ours: d.guidEventContext == OURS });
        }
        Ok(())
    }
}

#[implement(IMMNotificationClient)]
struct OnOutputs(Sender<Ask>);

impl OnOutputs_Impl {
    fn tell(&self) -> Result<()> {
        let _ = self.0.send(Ask::Outputs);
        Ok(())
    }
}

impl IMMNotificationClient_Impl for OnOutputs_Impl {
    fn OnDeviceStateChanged(&self, _: &PCWSTR, _: DEVICE_STATE) -> Result<()> {
        self.tell()
    }
    fn OnDeviceAdded(&self, _: &PCWSTR) -> Result<()> {
        self.tell()
    }
    fn OnDeviceRemoved(&self, _: &PCWSTR) -> Result<()> {
        self.tell()
    }
    fn OnDefaultDeviceChanged(&self, flow: EDataFlow, role: ERole, _: &PCWSTR) -> Result<()> {
        if flow == eRender && role == eMultimedia { self.tell() } else { Ok(()) }
    }
    fn OnPropertyValueChanged(&self, _: &PCWSTR, _: &PROPERTYKEY) -> Result<()> {
        Ok(())
    }
}

mod policy {
    #![allow(non_snake_case)]
    use super::*;

    /// Windows has no public way to change the output, so every volume app uses this one.
    /// It has kept the same shape since Windows 7.
    #[interface("f8679f50-850a-41cf-9c72-430f290290c8")]
    pub unsafe trait IPolicyConfig: IUnknown {
        pub unsafe fn GetMixFormat(&self) -> HRESULT;
        pub unsafe fn GetDeviceFormat(&self) -> HRESULT;
        pub unsafe fn ResetDeviceFormat(&self) -> HRESULT;
        pub unsafe fn SetDeviceFormat(&self) -> HRESULT;
        pub unsafe fn GetProcessingPeriod(&self) -> HRESULT;
        pub unsafe fn SetProcessingPeriod(&self) -> HRESULT;
        pub unsafe fn GetShareMode(&self) -> HRESULT;
        pub unsafe fn SetShareMode(&self) -> HRESULT;
        pub unsafe fn GetPropertyValue(&self) -> HRESULT;
        pub unsafe fn SetPropertyValue(&self) -> HRESULT;
        pub unsafe fn SetDefaultEndpoint(&self, id: PCWSTR, role: ERole) -> HRESULT;
    }
}
use policy::IPolicyConfig;
const POLICY_CONFIG: GUID = GUID::from_u128(0x870af99c_171d_4f9e_af0d_e63df40c2bc9);

fn take(text: PWSTR) -> String {
    unsafe {
        let s = text.to_string().unwrap_or_default();
        CoTaskMemFree(Some(text.0.cast()));
        s
    }
}

struct Current {
    volume: IAudioEndpointVolume,
    callback: IAudioEndpointVolumeCallback,
    id: String,
}

impl Current {
    fn find(all: &IMMDeviceEnumerator, own: &Sender<Ask>) -> Result<Self> {
        unsafe {
            let device = all.GetDefaultAudioEndpoint(eRender, eMultimedia)?;
            let volume: IAudioEndpointVolume = device.Activate(CLSCTX_ALL, None)?;
            let callback: IAudioEndpointVolumeCallback = OnVolume(own.clone()).into();
            volume.RegisterControlChangeNotify(&callback)?;
            Ok(Self { volume, callback, id: take(device.GetId()?) })
        }
    }
}

impl Drop for Current {
    fn drop(&mut self) {
        unsafe {
            let _ = self.volume.UnregisterControlChangeNotify(&self.callback);
        }
    }
}

fn outputs(all: &IMMDeviceEnumerator) -> Result<Vec<Output>> {
    unsafe {
        let list = all.EnumAudioEndpoints(eRender, DEVICE_STATE_ACTIVE)?;
        let mut out = vec![];
        for i in 0..list.GetCount()? {
            let d = list.Item(i)?;
            let value = d.OpenPropertyStore(STGM_READ)?.GetValue(&PKEY_Device_FriendlyName)?;
            let name = PropVariantToStringAlloc(&value).map(take).unwrap_or_default();
            // "Speakers (Realtek(R) Audio)": the first part is what people call it.
            let short = name.split(" (").next().unwrap_or(&name).to_string();
            out.push(Output { id: take(d.GetId()?), name: if short.is_empty() { name } else { short } });
        }
        Ok(out)
    }
}

fn watch(own: Sender<Ask>, from: Receiver<Ask>) -> Result<()> {
    unsafe {
        let all: IMMDeviceEnumerator = CoCreateInstance(&MMDeviceEnumerator, None, CLSCTX_ALL)?;
        let listener: IMMNotificationClient = OnOutputs(own.clone()).into();
        all.RegisterEndpointNotificationCallback(&listener)?;
        let mut current: Option<Current> = None;
        let mut state = Audio::default();
        let _ = own.send(Ask::Outputs);
        'life: while let Ok(first) = from.recv() {
            let (mut list, mut loud, mut changed) = (false, false, false);
            for ask in std::iter::once(first).chain(from.try_iter()) {
                let v = current.as_ref().map(|c| &c.volume);
                match ask {
                    Ask::Stop => break 'life,
                    Ask::Outputs => list = true,
                    Ask::Volume { volume, muted, ours } => {
                        let moved = (state.volume - volume).abs() > 0.001 || state.muted != muted;
                        (state.volume, state.muted) = (volume, muted);
                        changed |= moved;
                        loud |= !ours;
                    }
                    Ask::Set(to) => {
                        if let Some(v) = v {
                            let _ = v.SetMasterVolumeLevelScalar(to.clamp(0.0, 1.0), &OURS);
                            if state.muted && to > 0.0 {
                                let _ = v.SetMute(false, &OURS);
                            }
                        }
                    }
                    Ask::Mute => drop(v.map(|v| v.SetMute(!state.muted, &OURS))),
                    Ask::Use(id) => {
                        let policy: Result<IPolicyConfig> = CoCreateInstance(&POLICY_CONFIG, None, CLSCTX_INPROC_SERVER);
                        if let Some(p) = policy.or_log("change output") {
                            let id: Vec<u16> = id.encode_utf16().chain([0]).collect();
                            for role in [eConsole, eMultimedia, eCommunications] {
                                p.SetDefaultEndpoint(PCWSTR(id.as_ptr()), role).ok().or_log("change output");
                            }
                        }
                    }
                }
            }
            if list {
                drop(current.take());
                current = Current::find(&all, &own).ok();
                state.outputs = outputs(&all).unwrap_or_default();
                state.current = current.as_ref().map(|c| c.id.clone()).unwrap_or_default();
                if let Some(c) = &current {
                    state.volume = c.volume.GetMasterVolumeLevelScalar().unwrap_or(0.0);
                    state.muted = c.volume.GetMute().unwrap_or(BOOL(0)).as_bool();
                }
            }
            if list || changed || loud {
                let (now, loud) = (current.is_some().then(|| state.clone()), loud && !list);
                send(move |app| app.audio_changed(now, loud));
            }
        }
        drop(current);
        all.UnregisterEndpointNotificationCallback(&listener)
    }
}
