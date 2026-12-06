//! CPU, memory, network throughput and battery.

use parking_lot::Mutex;
use serde::Serialize;
use std::time::Instant;
use sysinfo::{CpuRefreshKind, MemoryRefreshKind, Networks, RefreshKind, System};

pub struct Stats {
    sys: System,
    nets: Networks,
    last: Instant,
}

#[derive(Serialize)]
pub struct Snapshot {
    pub cpu: f32,
    pub mem_used: u64,
    pub mem_total: u64,
    pub net_down: u64, // bytes/sec
    pub net_up: u64,
    pub net_connected: bool,
    pub battery: Option<Battery>,
}

#[derive(Serialize)]
pub struct Battery {
    pub percent: u8,
    pub charging: bool,
}

impl Stats {
    pub fn new() -> Mutex<Self> {
        let sys = System::new_with_specifics(
            RefreshKind::nothing()
                .with_cpu(CpuRefreshKind::nothing().with_cpu_usage())
                .with_memory(MemoryRefreshKind::nothing().with_ram()),
        );
        Mutex::new(Self { sys, nets: Networks::new_with_refreshed_list(), last: Instant::now() })
    }

    pub fn snapshot(&mut self) -> Snapshot {
        self.sys.refresh_cpu_usage();
        self.sys.refresh_memory();
        self.nets.refresh(true);
        let secs = self.last.elapsed().as_secs_f64().max(0.001);
        self.last = Instant::now();
        let (mut down, mut up, mut connected) = (0u64, 0u64, false);
        for (name, data) in self.nets.iter() {
            let lname = name.to_lowercase();
            if lname.contains("loopback") || lname.contains("vethernet") {
                continue;
            }
            down += data.received();
            up += data.transmitted();
            if data.total_received() > 0 {
                connected = true;
            }
        }
        Snapshot {
            cpu: self.sys.global_cpu_usage(),
            mem_used: self.sys.used_memory(),
            mem_total: self.sys.total_memory(),
            net_down: (down as f64 / secs) as u64,
            net_up: (up as f64 / secs) as u64,
            net_connected: connected,
            battery: battery(),
        }
    }
}

#[cfg(windows)]
fn battery() -> Option<Battery> {
    use windows::Win32::System::Power::{GetSystemPowerStatus, SYSTEM_POWER_STATUS};
    let mut s = SYSTEM_POWER_STATUS::default();
    unsafe { GetSystemPowerStatus(&mut s).ok()? };
    // BatteryFlag 128 = no system battery, 255 = unknown.
    if s.BatteryFlag & 128 != 0 || s.BatteryFlag == 255 || s.BatteryLifePercent > 100 {
        return None;
    }
    Some(Battery { percent: s.BatteryLifePercent, charging: s.ACLineStatus == 1 })
}

#[cfg(not(windows))]
fn battery() -> Option<Battery> {
    None
}
