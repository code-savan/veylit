//! The battery, and the brightness of the screen.

use std::sync::mpsc::{Receiver, Sender, channel};

use veylit_core::world::Battery;
use windows::Win32::Devices::Display::*;
use windows::Win32::Foundation::{HANDLE, HWND};
use windows::Win32::Graphics::Gdi::HMONITOR;
use windows::Win32::System::Com::*;
use windows::Win32::System::Power::{GetSystemPowerStatus, HPOWERNOTIFY, RegisterPowerSettingNotification, SYSTEM_POWER_STATUS, UnregisterPowerSettingNotification};
use windows::Win32::System::Rpc::{RPC_C_AUTHN_WINNT, RPC_C_AUTHZ_NONE};
use windows::Win32::System::SystemServices::{GUID_ACDC_POWER_SOURCE, GUID_BATTERY_PERCENTAGE_REMAINING};
use windows::Win32::System::Variant::VARIANT;
use windows::Win32::System::Wmi::*;
use windows::Win32::UI::WindowsAndMessaging::DEVICE_NOTIFY_WINDOW_HANDLE;
use windows::core::{BSTR, Error, PCWSTR, Result, w};

use super::paths::{OrLog, log};
use super::queue::send;

/// Asks Windows to tell the hub window when the charger or the charge changes.
pub struct BatteryWatch(Vec<HPOWERNOTIFY>);

impl BatteryWatch {
    pub fn new(hub: HWND) -> Self {
        let ask = |id| unsafe { RegisterPowerSettingNotification(HANDLE(hub.0), id, DEVICE_NOTIFY_WINDOW_HANDLE) };
        Self([&GUID_ACDC_POWER_SOURCE, &GUID_BATTERY_PERCENTAGE_REMAINING].into_iter().filter_map(|id| ask(id).or_log("battery")).collect())
    }
}

impl Drop for BatteryWatch {
    fn drop(&mut self) {
        for h in self.0.drain(..) {
            unsafe {
                let _ = UnregisterPowerSettingNotification(h);
            }
        }
    }
}

pub fn battery() -> Option<Battery> {
    let mut s = SYSTEM_POWER_STATUS::default();
    unsafe { GetSystemPowerStatus(&mut s).ok()? };
    // 128 means there is no battery, 255 that Windows can't tell.
    if s.BatteryFlag & 128 != 0 || s.BatteryLifePercent > 100 {
        return None;
    }
    Some(Battery {
        percent: s.BatteryLifePercent,
        plugged: s.ACLineStatus == 1,
        charging: s.BatteryFlag & 8 != 0,
        minutes: (s.BatteryLifeTime != u32::MAX).then_some(s.BatteryLifeTime / 60),
    })
}

/// Brightness: the built-in screen through Windows, which also tells us when it changes, or the
/// main monitor over its cable when there is no built-in one.
pub struct Brightness(Sender<f32>);

impl Brightness {
    pub fn start(primary: isize) -> Self {
        let (to, from) = channel();
        std::thread::Builder::new()
            .name("brightness".into())
            .stack_size(256 * 1024)
            .spawn(move || unsafe {
                if CoInitializeEx(None, COINIT_MULTITHREADED).is_ok() {
                    if let Err(e) = built_in(&from).or_else(|_| monitor(primary, &from)) {
                        log(&format!("no brightness to control here: {e}"));
                    }
                    CoUninitialize();
                }
            })
            .or_log("brightness thread");
        Self(to)
    }
    pub fn set(&self, to: f32) {
        let _ = self.0.send(to);
    }
}

/// Waits for the next wish and skips to the latest one; a slider sends many.
fn latest(from: &Receiver<f32>) -> Option<f32> {
    let first = from.recv().ok()?;
    Some(from.try_iter().last().unwrap_or(first).clamp(0.0, 1.0))
}

fn connect() -> Result<IWbemServices> {
    unsafe {
        let locator: IWbemLocator = CoCreateInstance(&WbemLocator, None, CLSCTX_INPROC_SERVER)?;
        let none = BSTR::new();
        let s = locator.ConnectServer(&BSTR::from("ROOT\\WMI"), &none, &none, &none, 0, &none, None)?;
        CoSetProxyBlanket(&s, RPC_C_AUTHN_WINNT, RPC_C_AUTHZ_NONE, PCWSTR::null(), RPC_C_AUTHN_LEVEL_CALL, RPC_C_IMP_LEVEL_IMPERSONATE, None, EOAC_NONE)?;
        Ok(s)
    }
}

/// The next answer, sleeping until there is one.
fn next(list: &IEnumWbemClassObject) -> Result<IWbemClassObject> {
    let mut row = [None];
    let mut n = 0;
    unsafe { list.Next(WBEM_INFINITE, &mut row, &mut n).ok()? };
    row[0].take().ok_or_else(Error::empty)
}

fn get(row: &IWbemClassObject, name: PCWSTR) -> Result<VARIANT> {
    let mut v = VARIANT::default();
    unsafe { row.Get(name, 0, &mut v, None, None)? };
    Ok(v)
}

fn built_in(from: &Receiver<f32>) -> Result<()> {
    unsafe {
        let wmi = connect()?;
        let wql = BSTR::from("WQL");
        let how = WBEM_FLAG_FORWARD_ONLY | WBEM_FLAG_RETURN_IMMEDIATELY;
        let now = next(&wmi.ExecQuery(&wql, &BSTR::from("SELECT * FROM WmiMonitorBrightness WHERE Active = TRUE"), how, None)?)?;
        let value = u32::try_from(&get(&now, w!("CurrentBrightness"))?)?;
        send(move |app| app.brightness_changed(value as f32 / 100.0, false));

        // A second thread sleeps inside Windows until the brightness changes.
        std::thread::Builder::new()
            .name("brightness events".into())
            .stack_size(128 * 1024)
            .spawn(|| {
                let _ = CoInitializeEx(None, COINIT_MULTITHREADED);
                let listen = || -> Result<()> {
                    let wmi = connect()?;
                    let events = wmi.ExecNotificationQuery(&BSTR::from("WQL"), &BSTR::from("SELECT * FROM WmiMonitorBrightnessEvent"), WBEM_FLAG_FORWARD_ONLY | WBEM_FLAG_RETURN_IMMEDIATELY, None)?;
                    loop {
                        let value = u32::try_from(&get(&next(&events)?, w!("Brightness"))?)?;
                        send(move |app| app.brightness_changed(value as f32 / 100.0, true));
                    }
                };
                listen().or_log("brightness events");
            })
            .or_log("brightness events");

        let class = BSTR::from("WmiMonitorBrightnessMethods");
        let (method, mut about) = (BSTR::from("WmiSetBrightness"), None);
        wmi.GetObject(&class, WBEM_GENERIC_FLAG_TYPE(0), None, Some(&mut about), None)?;
        let mut shape = None;
        about.ok_or_else(Error::empty)?.GetMethod(&method, 0, &mut shape, std::ptr::null_mut())?;
        let shape = shape.ok_or_else(Error::empty)?;
        let screen = next(&wmi.ExecQuery(&wql, &BSTR::from("SELECT * FROM WmiMonitorBrightnessMethods WHERE Active = TRUE"), how, None)?)?;
        let path = BSTR::try_from(&get(&screen, w!("__PATH"))?)?;
        while let Some(to) = latest(from) {
            let wish = shape.SpawnInstance(0)?;
            wish.Put(w!("Timeout"), 0, &VARIANT::from("0"), CIM_UINT32.0)?;
            wish.Put(w!("Brightness"), 0, &VARIANT::from(format!("{}", (to * 100.0).round() as u32).as_str()), CIM_UINT8.0)?;
            wmi.ExecMethod(&path, &method, WBEM_GENERIC_FLAG_TYPE(0), None, &wish, None, None).or_log("set brightness");
        }
        Ok(())
    }
}

fn monitor(primary: isize, from: &Receiver<f32>) -> Result<()> {
    unsafe {
        let screen = HMONITOR(primary as _);
        let mut n = 0;
        GetNumberOfPhysicalMonitorsFromHMONITOR(screen, &mut n)?;
        let mut all = vec![PHYSICAL_MONITOR::default(); n as usize];
        GetPhysicalMonitorsFromHMONITOR(screen, &mut all)?;
        let answer = (|| {
            let first = all.first().ok_or_else(Error::empty)?;
            let handle = first.hPhysicalMonitor;
            let (mut low, mut now, mut high) = (0, 0, 0);
            if GetMonitorBrightness(handle, &mut low, &mut now, &mut high) == 0 || high <= low {
                return Err(Error::from_thread());
            }
            let span = (high - low) as f32;
            send(move |app| app.brightness_changed((now.saturating_sub(low)) as f32 / span, false));
            while let Some(to) = latest(from) {
                SetMonitorBrightness(handle, low + (to * span).round() as u32);
            }
            Ok(())
        })();
        let _ = DestroyPhysicalMonitors(&all);
        answer
    }
}
