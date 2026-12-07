//! Update checks against the latest GitHub release. Halo Bar checks at
//! startup and every 6 hours, then offers the update; it never installs
//! without a click.

use parking_lot::Mutex;
use serde::Serialize;
use std::time::Duration;
use tauri::{AppHandle, Emitter, Manager};
use tauri_plugin_updater::{Update, UpdaterExt};

#[derive(Default)]
pub struct UpdateState {
    pending: Mutex<Option<Update>>,
    status: Mutex<Status>,
}

#[derive(Serialize, Clone, Default)]
pub struct Status {
    /// idle, checking, available, current, downloading, error
    pub state: String,
    pub current: String,
    pub available: Option<String>,
    pub notes: Option<String>,
    pub progress: Option<f32>,
    pub error: Option<String>,
}

fn set(app: &AppHandle, f: impl FnOnce(&mut Status)) {
    let st = app.state::<UpdateState>();
    let snapshot = {
        let mut s = st.status.lock();
        s.current = app.package_info().version.to_string();
        f(&mut s);
        s.clone()
    };
    let _ = app.emit("update-status", &snapshot);
    crate::set_update_menu(app, snapshot.available.as_deref());
}

pub async fn check(app: AppHandle) -> Status {
    set(&app, |s| {
        s.state = "checking".into();
        s.error = None;
    });
    let result = match app.updater() {
        Ok(u) => u.check().await,
        Err(e) => Err(e),
    };
    match result {
        Ok(Some(update)) => {
            let (v, notes) = (update.version.clone(), update.body.clone());
            *app.state::<UpdateState>().pending.lock() = Some(update);
            set(&app, |s| {
                s.state = "available".into();
                s.available = Some(v);
                s.notes = notes;
            });
        }
        Ok(None) => set(&app, |s| {
            s.state = "current".into();
            s.available = None;
        }),
        Err(e) => set(&app, |s| {
            s.state = "error".into();
            s.error = Some(e.to_string());
        }),
    }
    status(&app)
}

pub fn status(app: &AppHandle) -> Status {
    let mut s = app.state::<UpdateState>().status.lock().clone();
    s.current = app.package_info().version.to_string();
    if s.state.is_empty() {
        s.state = "idle".into();
    }
    s
}

pub async fn install(app: AppHandle) -> Result<(), String> {
    let update = app.state::<UpdateState>().pending.lock().clone();
    let Some(update) = update else { return Err("No update to install".into()) };
    set(&app, |s| {
        s.state = "downloading".into();
        s.progress = Some(0.0);
    });
    let mut got = 0usize;
    let progress_app = app.clone();
    let result = update
        .download_and_install(
            move |chunk, total| {
                got += chunk;
                if let Some(t) = total {
                    let p = got as f32 / t as f32;
                    set(&progress_app, |s| s.progress = Some(p));
                }
            },
            || {},
        )
        .await;
    match result {
        Ok(()) => {
            // Give the Windows taskbar back before the installer swaps us out.
            crate::teardown(&app);
            app.restart();
        }
        Err(e) => {
            set(&app, |s| {
                s.state = "error".into();
                s.error = Some(e.to_string());
                s.progress = None;
            });
            Err(e.to_string())
        }
    }
}

pub fn start_background_checks(app: AppHandle) {
    tauri::async_runtime::spawn(async move {
        // Let the bar settle before the first network call.
        tokio_sleep(Duration::from_secs(20)).await;
        loop {
            if app.state::<UpdateState>().status.lock().state != "downloading" {
                check(app.clone()).await;
            }
            tokio_sleep(Duration::from_secs(6 * 60 * 60)).await;
        }
    });
}

async fn tokio_sleep(d: Duration) {
    let _ = tauri::async_runtime::spawn_blocking(move || std::thread::sleep(d)).await;
}
