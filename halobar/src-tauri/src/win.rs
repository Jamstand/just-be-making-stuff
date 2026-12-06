//! Everything that talks to Windows directly: the appbar reservation,
//! hiding the stock taskbar, the window list, volume, media, desktops.

use base64::Engine;
use parking_lot::Mutex;
use serde::Serialize;
use std::collections::HashMap;
use windows::core::{w, PWSTR};
use windows::Win32::Foundation::*;
use windows::Win32::Graphics::Dwm::{DwmGetWindowAttribute, DWMWA_CLOAKED};
use windows::Win32::Graphics::Gdi::*;
use windows::Win32::System::Com::*;
use windows::Win32::System::Threading::*;
use windows::Win32::UI::Input::KeyboardAndMouse::*;
use windows::Win32::UI::Shell::*;
use windows::Win32::UI::WindowsAndMessaging::*;

// ---------------------------------------------------------------- appbar

pub struct Rect {
    pub x: i32,
    pub y: i32,
    pub w: i32,
    pub h: i32,
}

/// Rectangle of the primary monitor, in physical pixels.
pub fn primary_monitor() -> Rect {
    unsafe {
        let mon = MonitorFromPoint(POINT { x: 0, y: 0 }, MONITOR_DEFAULTTOPRIMARY);
        let mut info = MONITORINFO { cbSize: std::mem::size_of::<MONITORINFO>() as u32, ..Default::default() };
        let _ = GetMonitorInfoW(mon, &mut info);
        let r = info.rcMonitor;
        Rect { x: r.left, y: r.top, w: r.right - r.left, h: r.bottom - r.top }
    }
}

fn appbar_data(hwnd: HWND) -> APPBARDATA {
    APPBARDATA { cbSize: std::mem::size_of::<APPBARDATA>() as u32, hWnd: hwnd, ..Default::default() }
}

/// Register `hwnd` as an appbar on the given edge so Windows shrinks the
/// work area by `thickness` physical pixels. Returns the rect granted.
pub fn appbar_set(hwnd: isize, top: bool, thickness: i32) -> Rect {
    let hwnd = HWND(hwnd as _);
    let mon = primary_monitor();
    unsafe {
        let mut abd = appbar_data(hwnd);
        SHAppBarMessage(ABM_NEW, &mut abd);
        abd.uEdge = if top { ABE_TOP } else { ABE_BOTTOM };
        abd.rc = RECT { left: mon.x, right: mon.x + mon.w, top: mon.y, bottom: mon.y + mon.h };
        if top {
            abd.rc.bottom = abd.rc.top + thickness;
        } else {
            abd.rc.top = abd.rc.bottom - thickness;
        }
        SHAppBarMessage(ABM_QUERYPOS, &mut abd);
        // QUERYPOS may move the rect; keep the requested thickness.
        if top {
            abd.rc.bottom = abd.rc.top + thickness;
        } else {
            abd.rc.top = abd.rc.bottom - thickness;
        }
        SHAppBarMessage(ABM_SETPOS, &mut abd);
        let r = abd.rc;
        Rect { x: r.left, y: r.top, w: r.right - r.left, h: r.bottom - r.top }
    }
}

pub fn appbar_remove(hwnd: isize) {
    unsafe {
        let mut abd = appbar_data(HWND(hwnd as _));
        SHAppBarMessage(ABM_REMOVE, &mut abd);
    }
}

// ------------------------------------------------------- stock taskbar

static TASKBAR_STATE: Mutex<Option<isize>> = Mutex::new(None);

fn taskbar_windows() -> Vec<HWND> {
    let mut out = Vec::new();
    unsafe {
        if let Ok(h) = FindWindowW(w!("Shell_TrayWnd"), None) {
            out.push(h);
        }
        let mut prev = HWND::default();
        while let Ok(h) = FindWindowExW(None, prev, w!("Shell_SecondaryTrayWnd"), None) {
            if h.is_invalid() {
                break;
            }
            out.push(h);
            prev = h;
        }
    }
    out
}

/// Hide (or restore) the stock Windows taskbar. Hiding also switches it
/// to auto-hide so it stops reserving screen space; the original state
/// is restored on `false`.
pub fn set_taskbar_hidden(hidden: bool) {
    unsafe {
        let Ok(main) = FindWindowW(w!("Shell_TrayWnd"), None) else { return };
        let mut abd = appbar_data(main);
        let mut saved = TASKBAR_STATE.lock();
        if hidden {
            if saved.is_none() {
                *saved = Some(SHAppBarMessage(ABM_GETSTATE, &mut abd) as isize);
            }
            abd.lParam = LPARAM(ABS_AUTOHIDE as isize);
            SHAppBarMessage(ABM_SETSTATE, &mut abd);
            for h in taskbar_windows() {
                let _ = ShowWindow(h, SW_HIDE);
            }
        } else {
            if let Some(state) = saved.take() {
                abd.lParam = LPARAM(state);
                SHAppBarMessage(ABM_SETSTATE, &mut abd);
            }
            for h in taskbar_windows() {
                let _ = ShowWindow(h, SW_SHOWNOACTIVATE);
            }
        }
    }
}

/// Explorer sometimes re-shows its taskbar (e.g. after the Start menu
/// opens). Called periodically while hiding is on.
pub fn keep_taskbar_hidden() {
    unsafe {
        for h in taskbar_windows() {
            if IsWindowVisible(h).as_bool() {
                let _ = ShowWindow(h, SW_HIDE);
            }
        }
    }
}

// --------------------------------------------------------- window list

#[derive(Serialize, Clone)]
pub struct WindowInfo {
    pub hwnd: isize,
    pub title: String,
    pub exe: String,
    pub icon: Option<String>, // data: URL
    pub active: bool,
    pub minimized: bool,
}

static ICON_CACHE: Mutex<Option<HashMap<String, Option<String>>>> = Mutex::new(None);
static LAST_ACTIVE: Mutex<isize> = Mutex::new(0);

fn window_pid(h: HWND) -> u32 {
    let mut pid = 0u32;
    unsafe { GetWindowThreadProcessId(h, Some(&mut pid)) };
    pid
}

fn is_app_window(h: HWND) -> bool {
    unsafe {
        if !IsWindowVisible(h).as_bool() {
            return false;
        }
        if GetWindow(h, GW_OWNER).map(|o| !o.is_invalid()).unwrap_or(false) {
            return false;
        }
        let ex = GetWindowLongPtrW(h, GWL_EXSTYLE) as u32;
        if ex & WS_EX_TOOLWINDOW.0 != 0 && ex & WS_EX_APPWINDOW.0 == 0 {
            return false;
        }
        // Cloaked windows are UWP placeholders or live on another desktop.
        let mut cloaked = 0u32;
        let _ = DwmGetWindowAttribute(
            h,
            DWMWA_CLOAKED,
            &mut cloaked as *mut _ as *mut _,
            std::mem::size_of::<u32>() as u32,
        );
        if cloaked != 0 {
            return false;
        }
        GetWindowTextLengthW(h) > 0 && window_pid(h) != std::process::id()
    }
}

fn window_title(h: HWND) -> String {
    let mut buf = [0u16; 512];
    let n = unsafe { GetWindowTextW(h, &mut buf) };
    String::from_utf16_lossy(&buf[..n.max(0) as usize])
}

fn exe_path(pid: u32) -> Option<String> {
    unsafe {
        let proc = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, pid).ok()?;
        let mut buf = [0u16; 1024];
        let mut len = buf.len() as u32;
        let ok = QueryFullProcessImageNameW(proc, PROCESS_NAME_WIN32, PWSTR(buf.as_mut_ptr()), &mut len);
        let _ = CloseHandle(proc);
        ok.ok()?;
        Some(String::from_utf16_lossy(&buf[..len as usize]))
    }
}

pub fn list_windows() -> Vec<WindowInfo> {
    unsafe extern "system" fn collect(h: HWND, lp: LPARAM) -> BOOL {
        let out = &mut *(lp.0 as *mut Vec<HWND>);
        if is_app_window(h) {
            out.push(h);
        }
        TRUE
    }
    let mut hwnds: Vec<HWND> = Vec::new();
    unsafe {
        let _ = EnumWindows(Some(collect), LPARAM(&mut hwnds as *mut _ as isize));
    }

    // Remember the last focused window that isn't ours, so clicking the bar
    // (which takes focus) doesn't lose track of what was active.
    let fg = unsafe { GetForegroundWindow() };
    if !fg.is_invalid() && window_pid(fg) != std::process::id() {
        *LAST_ACTIVE.lock() = fg.0 as isize;
    }
    let active = *LAST_ACTIVE.lock();

    let mut cache = ICON_CACHE.lock();
    let cache = cache.get_or_insert_with(HashMap::new);
    let mut list: Vec<WindowInfo> = hwnds
        .into_iter()
        .map(|h| {
            let path = exe_path(window_pid(h)).unwrap_or_default();
            let exe = path.rsplit('\\').next().unwrap_or("").to_string();
            // Key by exe so all windows of one app share an icon; UWP
            // frame hosts are keyed per window since they host many apps.
            let key = if exe.eq_ignore_ascii_case("ApplicationFrameHost.exe") {
                format!("{}#{}", exe, h.0 as isize)
            } else {
                path.clone()
            };
            let icon = cache.entry(key).or_insert_with(|| window_icon(h)).clone();
            WindowInfo {
                hwnd: h.0 as isize,
                title: window_title(h),
                exe,
                icon,
                active: h.0 as isize == active,
                minimized: unsafe { IsIconic(h).as_bool() },
            }
        })
        .collect();
    // EnumWindows returns z-order; sort by hwnd for a stable left-to-right order.
    list.sort_by_key(|w| w.hwnd);
    if cache.len() > 256 {
        cache.clear();
    }
    list
}

pub fn focus_window(hwnd: isize) {
    let h = HWND(hwnd as _);
    unsafe {
        let is_active = *LAST_ACTIVE.lock() == hwnd;
        if IsIconic(h).as_bool() {
            let _ = ShowWindow(h, SW_RESTORE);
            let _ = SetForegroundWindow(h);
        } else if is_active {
            let _ = ShowWindow(h, SW_MINIMIZE);
            *LAST_ACTIVE.lock() = 0;
        } else {
            let _ = SetForegroundWindow(h);
        }
    }
}

pub fn close_window(hwnd: isize) {
    unsafe {
        let _ = PostMessageW(HWND(hwnd as _), WM_CLOSE, WPARAM(0), LPARAM(0));
    }
}

fn window_icon(h: HWND) -> Option<String> {
    unsafe {
        let mut res = 0usize;
        let mut hicon = HICON::default();
        for kind in [ICON_BIG, ICON_SMALL2, ICON_SMALL] {
            let _ = SendMessageTimeoutW(h, WM_GETICON, WPARAM(kind as usize), LPARAM(0), SMTO_ABORTIFHUNG, 50, Some(&mut res));
            if res != 0 {
                hicon = HICON(res as _);
                break;
            }
        }
        if hicon.is_invalid() {
            let c = GetClassLongPtrW(h, GCLP_HICON);
            if c != 0 {
                hicon = HICON(c as _);
            }
        }
        if hicon.is_invalid() {
            return None;
        }
        icon_to_png(hicon)
    }
}

unsafe fn icon_to_png(hicon: HICON) -> Option<String> {
    let mut info = ICONINFO::default();
    GetIconInfo(hicon, &mut info).ok()?;
    let cleanup = |info: &ICONINFO| {
        if !info.hbmColor.is_invalid() {
            let _ = DeleteObject(info.hbmColor);
        }
        if !info.hbmMask.is_invalid() {
            let _ = DeleteObject(info.hbmMask);
        }
    };
    if info.hbmColor.is_invalid() {
        cleanup(&info);
        return None;
    }
    let mut bmp = BITMAP::default();
    GetObjectW(info.hbmColor, std::mem::size_of::<BITMAP>() as i32, Some(&mut bmp as *mut _ as *mut _));
    let (w, h) = (bmp.bmWidth, bmp.bmHeight);
    if w <= 0 || h <= 0 || w > 256 || h > 256 {
        cleanup(&info);
        return None;
    }
    let mut bi = BITMAPINFO {
        bmiHeader: BITMAPINFOHEADER {
            biSize: std::mem::size_of::<BITMAPINFOHEADER>() as u32,
            biWidth: w,
            biHeight: -h, // top-down
            biPlanes: 1,
            biBitCount: 32,
            biCompression: BI_RGB.0,
            ..Default::default()
        },
        ..Default::default()
    };
    let mut px = vec![0u8; (w * h * 4) as usize];
    let dc = CreateCompatibleDC(None);
    let lines = GetDIBits(dc, info.hbmColor, 0, h as u32, Some(px.as_mut_ptr() as *mut _), &mut bi, DIB_RGB_COLORS);
    let _ = DeleteDC(dc);
    cleanup(&info);
    if lines == 0 {
        return None;
    }
    // BGRA -> RGBA; legacy icons have no alpha channel at all.
    let has_alpha = px.chunks(4).any(|p| p[3] != 0);
    for p in px.chunks_mut(4) {
        p.swap(0, 2);
        if !has_alpha {
            p[3] = 255;
        }
    }
    let mut out = Vec::new();
    {
        let mut enc = png::Encoder::new(&mut out, w as u32, h as u32);
        enc.set_color(png::ColorType::Rgba);
        enc.set_depth(png::BitDepth::Eight);
        let mut writer = enc.write_header().ok()?;
        writer.write_image_data(&px).ok()?;
    }
    Some(format!("data:image/png;base64,{}", base64::engine::general_purpose::STANDARD.encode(out)))
}

// ------------------------------------------------------------ start key

pub fn press_start() {
    let key = |flags| INPUT {
        r#type: INPUT_KEYBOARD,
        Anonymous: INPUT_0 { ki: KEYBDINPUT { wVk: VK_LWIN, dwFlags: flags, ..Default::default() } },
    };
    let inputs = [key(KEYBD_EVENT_FLAGS(0)), key(KEYEVENTF_KEYUP)];
    unsafe { SendInput(&inputs, std::mem::size_of::<INPUT>() as i32) };
}

// --------------------------------------------------------------- volume

fn com_init() {
    unsafe {
        let _ = CoInitializeEx(None, COINIT_MULTITHREADED);
    }
}

fn endpoint_volume() -> windows::core::Result<windows::Win32::Media::Audio::Endpoints::IAudioEndpointVolume> {
    use windows::Win32::Media::Audio::*;
    com_init();
    unsafe {
        let enumerator: IMMDeviceEnumerator = CoCreateInstance(&MMDeviceEnumerator, None, CLSCTX_ALL)?;
        let device = enumerator.GetDefaultAudioEndpoint(eRender, eConsole)?;
        device.Activate(CLSCTX_ALL, None)
    }
}

#[derive(Serialize)]
pub struct Volume {
    pub level: f32, // 0..1
    pub muted: bool,
}

pub fn get_volume() -> Option<Volume> {
    let ep = endpoint_volume().ok()?;
    unsafe {
        Some(Volume { level: ep.GetMasterVolumeLevelScalar().ok()?, muted: ep.GetMute().ok()?.as_bool() })
    }
}

pub fn set_volume(level: Option<f32>, muted: Option<bool>) {
    if let Ok(ep) = endpoint_volume() {
        unsafe {
            if let Some(l) = level {
                let _ = ep.SetMasterVolumeLevelScalar(l.clamp(0.0, 1.0), std::ptr::null());
            }
            if let Some(m) = muted {
                let _ = ep.SetMute(m, std::ptr::null());
            }
        }
    }
}

// ---------------------------------------------------------------- media

#[derive(Serialize)]
pub struct Media {
    pub title: String,
    pub artist: String,
    pub playing: bool,
    pub source: String,
}

fn media_session(
) -> windows::core::Result<windows::Media::Control::GlobalSystemMediaTransportControlsSession> {
    use windows::Media::Control::GlobalSystemMediaTransportControlsSessionManager as Mgr;
    Mgr::RequestAsync()?.get()?.GetCurrentSession()
}

pub fn get_media() -> Option<Media> {
    use windows::Media::Control::GlobalSystemMediaTransportControlsSessionPlaybackStatus as S;
    let s = media_session().ok()?;
    let props = s.TryGetMediaPropertiesAsync().ok()?.get().ok()?;
    let status = s.GetPlaybackInfo().ok()?.PlaybackStatus().ok()?;
    let title = props.Title().map(|t| t.to_string()).unwrap_or_default();
    if title.is_empty() {
        return None;
    }
    Some(Media {
        title,
        artist: props.Artist().map(|t| t.to_string()).unwrap_or_default(),
        playing: status == S::Playing,
        source: s.SourceAppUserModelId().map(|t| t.to_string()).unwrap_or_default(),
    })
}

pub fn media_action(action: &str) {
    if let Ok(s) = media_session() {
        let r = match action {
            "toggle" => s.TryTogglePlayPauseAsync(),
            "next" => s.TrySkipNextAsync(),
            "prev" => s.TrySkipPreviousAsync(),
            _ => return,
        };
        if let Ok(op) = r {
            let _ = op.get();
        }
    }
}

// ------------------------------------------------------------- desktops

#[derive(Serialize)]
pub struct Desktops {
    pub count: u32,
    pub current: u32,
    pub names: Vec<String>,
}

pub fn get_desktops() -> Option<Desktops> {
    // The virtual-desktop COM API is undocumented and can panic or fail
    // on unsupported Windows builds; never let that take the bar down.
    std::panic::catch_unwind(|| {
        let desktops = winvd::get_desktops().ok()?;
        let current = winvd::get_current_desktop().ok()?.get_index().ok()?;
        let names = desktops.iter().map(|d| d.get_name().unwrap_or_default()).collect::<Vec<_>>();
        Some(Desktops { count: names.len() as u32, current, names })
    })
    .ok()
    .flatten()
}

pub fn switch_desktop(index: u32) {
    let _ = std::panic::catch_unwind(|| winvd::switch_desktop(index));
}
