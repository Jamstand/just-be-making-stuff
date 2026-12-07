// Release builds have no console window.
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod config;
mod stats;
mod updater;
#[cfg(windows)]
mod win;
#[cfg(not(windows))]
#[path = "win_stub.rs"]
mod win;

use config::Config;
use parking_lot::Mutex;
use std::time::Duration;
use tauri::{
    menu::{Menu, MenuItem},
    tray::TrayIconBuilder,
    Wry,
    AppHandle, Emitter, LogicalSize, Manager, PhysicalPosition, PhysicalSize, RunEvent, State,
    WebviewUrl, WebviewWindow, WebviewWindowBuilder,
};

struct AppState {
    config: Mutex<Config>,
    stats: Mutex<stats::Stats>,
}

const BUILTIN_THEMES: &[(&str, &str)] = &[
    ("glass", include_str!("../../ui/themes/glass.css")),
    ("midnight", include_str!("../../ui/themes/midnight.css")),
    ("paper", include_str!("../../ui/themes/paper.css")),
    ("slate", include_str!("../../ui/themes/slate.css")),
];

// ------------------------------------------------------------- layout

fn hwnd_of(w: &WebviewWindow) -> isize {
    #[cfg(windows)]
    {
        w.hwnd().map(|h| h.0 as isize).unwrap_or(0)
    }
    #[cfg(not(windows))]
    {
        let _ = w;
        0
    }
}

/// Size and place the bar window, reserve screen space and hide the
/// stock taskbar according to `cfg`.
fn apply_layout(app: &AppHandle, cfg: &Config) {
    let Some(bar) = app.get_webview_window("bar") else { return };
    let scale = bar.scale_factor().unwrap_or(1.0);
    let top = cfg.position != "bottom";
    let logical = cfg.height + if cfg.floating { cfg.margin * 2 } else { 0 };
    let thickness = (logical as f64 * scale).round() as i32;
    let hwnd = hwnd_of(&bar);
    // Release the stock taskbar's space before claiming the edge.
    win::set_taskbar_hidden(cfg.hide_windows_taskbar);

    let rect = if cfg.reserve_space {
        win::appbar_set(hwnd, top, thickness)
    } else {
        win::appbar_remove(hwnd);
        let m = win::primary_monitor();
        win::Rect { x: m.x, y: if top { m.y } else { m.y + m.h - thickness }, w: m.w, h: thickness }
    };
    let _ = bar.set_size(PhysicalSize::new(rect.w as u32, rect.h as u32));
    let _ = bar.set_position(PhysicalPosition::new(rect.x, rect.y));
}

pub(crate) fn teardown(app: &AppHandle) {
    if let Some(bar) = app.get_webview_window("bar") {
        win::appbar_remove(hwnd_of(&bar));
    }
    win::set_taskbar_hidden(false);
}

// ----------------------------------------------------------- commands

#[tauri::command]
fn get_config(state: State<AppState>) -> Config {
    state.config.lock().clone()
}

#[tauri::command]
fn save_config(app: AppHandle, state: State<AppState>, config: Config) -> Result<(), String> {
    config::save(&config).map_err(|e| e.to_string())?;
    *state.config.lock() = config.clone();
    apply_layout(&app, &config);
    let _ = app.emit("config", &config);
    Ok(())
}

#[tauri::command]
fn list_themes() -> Vec<String> {
    let mut names: Vec<String> = BUILTIN_THEMES.iter().map(|(n, _)| n.to_string()).collect();
    if let Ok(rd) = std::fs::read_dir(config::themes_dir()) {
        for e in rd.flatten() {
            let p = e.path();
            if p.extension().and_then(|x| x.to_str()) == Some("css") {
                if let Some(stem) = p.file_stem().and_then(|s| s.to_str()) {
                    if !names.iter().any(|n| n == stem) {
                        names.push(stem.to_string());
                    }
                }
            }
        }
    }
    names
}

#[tauri::command]
fn get_theme_css(name: String) -> String {
    let safe: String = name.chars().filter(|c| c.is_alphanumeric() || *c == '-' || *c == '_').collect();
    // A user file overrides a built-in of the same name.
    if let Ok(css) = std::fs::read_to_string(config::themes_dir().join(format!("{safe}.css"))) {
        return css;
    }
    BUILTIN_THEMES.iter().find(|(n, _)| *n == safe).unwrap_or(&BUILTIN_THEMES[0]).1.to_string()
}

#[tauri::command]
fn open_data_folder() {
    let dir = config::data_dir();
    // Seed the themes folder with an example to copy from.
    let example = config::themes_dir().join("my-theme.css");
    if !example.exists() {
        let _ = std::fs::write(&example, BUILTIN_THEMES[0].1);
    }
    #[cfg(windows)]
    let _ = std::process::Command::new("explorer").arg(dir).spawn();
    #[cfg(not(windows))]
    let _ = dir;
}

#[tauri::command(async)]
fn windows() -> Vec<win::WindowInfo> {
    win::list_windows()
}

#[tauri::command]
fn focus_window(hwnd: isize) {
    win::focus_window(hwnd)
}

#[tauri::command]
fn close_window(hwnd: isize) {
    win::close_window(hwnd)
}

#[tauri::command(async)]
fn stats(state: State<'_, AppState>) -> stats::Snapshot {
    state.stats.lock().snapshot()
}

#[tauri::command(async)]
fn volume() -> Option<win::Volume> {
    win::get_volume()
}

#[tauri::command(async)]
fn set_volume(level: Option<f32>, muted: Option<bool>) {
    win::set_volume(level, muted)
}

#[tauri::command(async)]
fn media() -> Option<win::Media> {
    win::get_media()
}

#[tauri::command(async)]
fn media_action(action: String) {
    win::media_action(&action)
}

#[tauri::command(async)]
fn desktops() -> Option<win::Desktops> {
    win::get_desktops()
}

#[tauri::command(async)]
fn switch_desktop(index: u32) {
    win::switch_desktop(index)
}

#[tauri::command]
fn press_start() {
    win::press_start()
}

/// Show the popup window (calendar, volume, media) anchored to a point on
/// the bar. `x` is in the bar's CSS pixels; width/height are CSS pixels.
#[tauri::command]
fn show_popup(app: AppHandle, state: State<AppState>, kind: String, x: f64, width: f64, height: f64) {
    let (Some(bar), Some(popup)) = (app.get_webview_window("bar"), app.get_webview_window("popup")) else {
        return;
    };
    let cfg = state.config.lock().clone();
    let scale = bar.scale_factor().unwrap_or(1.0);
    let Ok(bar_pos) = bar.outer_position() else { return };
    let Ok(bar_size) = bar.outer_size() else { return };
    let gap = 6.0 * scale;
    let (pw, ph) = (width * scale, height * scale);
    let mut px = bar_pos.x as f64 + x * scale - pw / 2.0;
    let margin = 8.0 * scale;
    px = px.clamp(bar_pos.x as f64 + margin, bar_pos.x as f64 + bar_size.width as f64 - pw - margin);
    let py = if cfg.position == "bottom" {
        bar_pos.y as f64 - ph - gap
    } else {
        bar_pos.y as f64 + bar_size.height as f64 + gap
    };
    let _ = popup.set_size(LogicalSize::new(width, height));
    let _ = popup.set_position(PhysicalPosition::new(px.round() as i32, py.round() as i32));
    let _ = popup.emit("popup", kind);
    let _ = popup.show();
    let _ = popup.set_focus();
}

#[tauri::command]
fn hide_popup(app: AppHandle) {
    if let Some(p) = app.get_webview_window("popup") {
        let _ = p.hide();
    }
}

/// Must not run inside a synchronous command: creating a webview there
/// deadlocks WebView2 on Windows and leaves a blank white window.
#[tauri::command]
async fn open_settings(app: AppHandle) {
    open_settings_window(&app);
}

fn open_settings_window(app: &AppHandle) {
    if let Some(w) = app.get_webview_window("settings") {
        let _ = w.unminimize();
        let _ = w.show();
        let _ = w.set_focus();
        return;
    }
    let _ = WebviewWindowBuilder::new(app, "settings", WebviewUrl::App("settings.html".into()))
        .title("Halo Bar Settings")
        .inner_size(760.0, 640.0)
        .min_inner_size(560.0, 480.0)
        .center()
        .build();
}

/// The tray item that offers an update (hidden text until one exists).
struct UpdateMenuItem(MenuItem<Wry>);

pub(crate) fn set_update_menu(app: &AppHandle, version: Option<&str>) {
    if let Some(item) = app.try_state::<UpdateMenuItem>() {
        let _ = match version {
            Some(v) => item.0.set_text(format!("Install update {v}")),
            None => item.0.set_text("Check for updates"),
        };
    }
}

#[tauri::command]
fn update_status(app: AppHandle) -> updater::Status {
    updater::status(&app)
}

#[tauri::command]
async fn check_update(app: AppHandle) -> updater::Status {
    updater::check(app).await
}

#[tauri::command]
async fn install_update(app: AppHandle) -> Result<(), String> {
    updater::install(app).await
}

#[tauri::command]
fn quit(app: AppHandle) {
    teardown(&app);
    app.exit(0);
}

// --------------------------------------------------------------- main

fn main() {
    // If anything panics, put the user's taskbar back before dying.
    let prev = std::panic::take_hook();
    std::panic::set_hook(Box::new(move |info| {
        win::set_taskbar_hidden(false);
        prev(info);
    }));

    let cfg = config::load();
    let app = tauri::Builder::default()
        .plugin(tauri_plugin_updater::Builder::new().build())
        .manage(updater::UpdateState::default())
        .manage(AppState { config: Mutex::new(cfg.clone()), stats: stats::Stats::new() })
        .invoke_handler(tauri::generate_handler![
            get_config, save_config, list_themes, get_theme_css, open_data_folder,
            windows, focus_window, close_window, stats, volume, set_volume, media,
            media_action, desktops, switch_desktop, press_start, show_popup, hide_popup,
            open_settings, quit, update_status, check_update, install_update
        ])
        .setup(move |app| {
            let handle = app.handle().clone();

            WebviewWindowBuilder::new(app, "bar", WebviewUrl::App("index.html".into()))
                .title("Halo Bar")
                .decorations(false)
                .transparent(true)
                .shadow(false)
                .resizable(false)
                .always_on_top(true)
                .skip_taskbar(true)
                .focused(false)
                .inner_size(800.0, 40.0)
                .build()?;

            WebviewWindowBuilder::new(app, "popup", WebviewUrl::App("popup.html".into()))
                .title("Halo Bar Popup")
                .decorations(false)
                .transparent(true)
                .shadow(false)
                .resizable(false)
                .always_on_top(true)
                .skip_taskbar(true)
                .visible(false)
                .inner_size(320.0, 340.0)
                .build()?;

            apply_layout(&handle, &cfg);
            // Explorer takes a moment to give up the taskbar's work area;
            // place the bar again once it has.
            {
                let h = handle.clone();
                let cfg = cfg.clone();
                std::thread::spawn(move || {
                    std::thread::sleep(Duration::from_millis(1500));
                    let h2 = h.clone();
                    let _ = h.run_on_main_thread(move || apply_layout(&h2, &cfg));
                });
            }

            // Tray icon: the way back to settings if the bar is misplaced.
            let settings = MenuItem::with_id(app, "settings", "Settings…", true, None::<&str>)?;
            let reload = MenuItem::with_id(app, "reload", "Reload bar", true, None::<&str>)?;
            let quit_i = MenuItem::with_id(app, "quit", "Quit Halo Bar", true, None::<&str>)?;
            let update_i = MenuItem::with_id(app, "update", "Check for updates", true, None::<&str>)?;
            app.manage(UpdateMenuItem(update_i.clone()));
            let menu = Menu::with_items(app, &[&settings, &update_i, &reload, &quit_i])?;
            TrayIconBuilder::new()
                .icon(app.default_window_icon().cloned().expect("bundle icon"))
                .tooltip("Halo Bar")
                .menu(&menu)
                .on_menu_event(|app, e| match e.id.as_ref() {
                    "settings" => open_settings_window(app),
                    "reload" => {
                        if let Some(b) = app.get_webview_window("bar") {
                            let _ = b.eval("location.reload()");
                        }
                        let cfg = app.state::<AppState>().config.lock().clone();
                        apply_layout(app, &cfg);
                    }
                    "update" => {
                        let app = app.clone();
                        tauri::async_runtime::spawn(async move {
                            let pending = updater::status(&app).state == "available";
                            if pending {
                                let _ = updater::install(app).await;
                            } else {
                                updater::check(app).await;
                            }
                        });
                    }
                    "quit" => quit(app.clone()),
                    _ => {}
                })
                .build(app)?;

            updater::start_background_checks(handle.clone());

            // Hot-reload config.json edited by hand, and keep explorer's
            // taskbar hidden when it tries to come back.
            std::thread::spawn(move || {
                let mut last = config::modified_time();
                loop {
                    std::thread::sleep(Duration::from_millis(1500));
                    let now = config::modified_time();
                    let state = handle.state::<AppState>();
                    if now != last {
                        last = now;
                        let fresh = config::load();
                        let changed = *state.config.lock() != fresh;
                        if changed {
                            *state.config.lock() = fresh.clone();
                            let h = handle.clone();
                            let _ = handle.run_on_main_thread(move || apply_layout(&h, &fresh));
                            let _ = handle.emit("config", state.config.lock().clone());
                        }
                    }
                    if state.config.lock().hide_windows_taskbar {
                        win::keep_taskbar_hidden();
                    }
                }
            });
            Ok(())
        })
        .build(tauri::generate_context!())
        .expect("failed to start Halo Bar");

    app.run(|app, event| match event {
        RunEvent::ExitRequested { api, code, .. } => {
            // Closing the settings window must not quit the bar.
            if code.is_none() {
                api.prevent_exit();
            }
        }
        RunEvent::Exit => teardown(app),
        _ => {}
    });
}
