//! Bluetooth things, as they connect and leave. Windows keeps the list; we only listen.

use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};

use veylit_core::world::{Device, DeviceKind};
use windows::Devices::Enumeration::{DeviceInformation, DeviceInformationKind, DeviceInformationUpdate, DeviceWatcher};
use windows::Foundation::{IPropertyValue, TypedEventHandler};
use windows::Win32::System::Com::{COINIT_MULTITHREADED, CoInitializeEx};
use windows::core::{HSTRING, IInspectable, Interface, Result};
use windows_collections::{IIterable, IMapView};

use super::paths::OrLog;
use super::queue::send;

const CLASSIC: &str = "{e0cbf06c-cd8b-4647-bb8a-263b43f0f974}";
const LOW_ENERGY: &str = "{bb7bb05e-5972-42b5-94aa-76eaa7084d49}";
const MAJOR: &str = "System.Devices.Aep.Bluetooth.Cod.Major";
const MINOR: &str = "System.Devices.Aep.Bluetooth.Cod.Minor";
const CONTAINER: &str = "System.Devices.Aep.ContainerId";
/// What the Settings app itself reads for "Battery: 80%".
const CHARGE: &str = "{104EA319-6EE2-4701-BD47-8DDBF425BBE5} 2";

pub struct Nearby(DeviceWatcher);

type Values = IMapView<HSTRING, IInspectable>;

fn value(all: &Values, name: &str) -> Option<IPropertyValue> {
    all.Lookup(&HSTRING::from(name)).ok()?.cast().ok()
}

fn names(list: &[&str]) -> IIterable<HSTRING> {
    list.iter().map(|n| HSTRING::from(*n)).collect::<Vec<_>>().into()
}

/// The battery sits on another entry of the same thing, found by the box they share.
fn charge(container: &str) -> Option<u8> {
    let filter = HSTRING::from(format!("System.Devices.ContainerId:=\"{container}\""));
    let found = DeviceInformation::FindAllAsyncWithKindAqsFilterAndAdditionalProperties(&filter, &names(&[CHARGE]), DeviceInformationKind::Device).ok()?.join().ok()?;
    found.into_iter().find_map(|d| value(&d.Properties().ok()?, CHARGE)?.GetUInt8().ok()).filter(|p| *p <= 100)
}

fn describe(d: &DeviceInformation) -> Result<(Device, Option<String>)> {
    let all = d.Properties()?;
    let class = |n| value(&all, n).and_then(|v| v.GetUInt32().ok().or(v.GetUInt16().ok().map(u32::from)).or(v.GetUInt8().ok().map(u32::from))).unwrap_or(0);
    let container = value(&all, CONTAINER).and_then(|v| v.GetGuid().ok()).map(|g| format!("{{{g:?}}}"));
    let name = d.Name()?.to_string_lossy();
    let kind = DeviceKind::from_class(class(MAJOR), class(MINOR)).or_by_name(&name);
    Ok((Device { id: d.Id()?.to_string_lossy(), name, kind, battery: container.as_deref().and_then(charge) }, container))
}

impl Nearby {
    pub fn start() -> Result<Self> {
        let filter = format!(
            "(System.Devices.Aep.ProtocolId:=\"{CLASSIC}\" OR System.Devices.Aep.ProtocolId:=\"{LOW_ENERGY}\") AND System.Devices.Aep.IsConnected:=System.StructuredQueryType.Boolean#True"
        );
        let w = DeviceInformation::CreateWatcherWithKindAqsFilterAndAdditionalProperties(&filter.into(), &names(&[MAJOR, MINOR, CONTAINER]), DeviceInformationKind::AssociationEndpoint)?;
        // Things already connected when Veylit starts are not news.
        let settled = Arc::new(AtomicBool::new(false));
        let quiet = settled.clone();
        w.Added(&TypedEventHandler::new(move |_, d: windows::core::Ref<DeviceInformation>| {
            let (d, news) = (d.ok()?.clone(), settled.load(Ordering::Relaxed));
            std::thread::spawn(move || {
                unsafe {
                    let _ = CoInitializeEx(None, COINIT_MULTITHREADED);
                }
                if news {
                    // Headphones report their charge a moment after they connect.
                    std::thread::sleep(std::time::Duration::from_millis(1200));
                }
                if let Some((device, _)) = describe(&d).or_log("bluetooth")
                    && !device.name.is_empty()
                {
                    send(move |app| app.device_here(device, news));
                }
            });
            Ok(())
        }))?;
        w.Removed(&TypedEventHandler::new(|_, d: windows::core::Ref<DeviceInformationUpdate>| {
            let id = d.ok()?.Id()?.to_string_lossy();
            send(move |app| app.device_gone(&id));
            Ok(())
        }))?;
        // Without someone listening for updates, Windows never finishes the first list.
        w.Updated(&TypedEventHandler::new(|_, _| Ok(())))?;
        w.EnumerationCompleted(&TypedEventHandler::new(move |_, _| {
            quiet.store(true, Ordering::Relaxed);
            Ok(())
        }))?;
        w.Start()?;
        Ok(Self(w))
    }
}

impl Drop for Nearby {
    fn drop(&mut self) {
        let _ = self.0.Stop();
    }
}
