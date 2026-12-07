//! No-op stand-ins so the UI can be developed on non-Windows machines.
#![allow(dead_code)]
use serde::Serialize;

pub struct Rect { pub x: i32, pub y: i32, pub w: i32, pub h: i32 }
pub fn primary_monitor() -> Rect { Rect { x: 0, y: 0, w: 1920, h: 1080 } }
pub fn appbar_set(_: isize, top: bool, t: i32) -> Rect {
    Rect { x: 0, y: if top { 0 } else { 1080 - t }, w: 1920, h: t }
}
pub fn appbar_remove(_: isize) {}
pub fn set_taskbar_hidden(_: bool) {}
pub fn keep_taskbar_hidden() {}

#[derive(Serialize, Clone)]
pub struct WindowInfo { pub hwnd: isize, pub title: String, pub exe: String, pub icon: Option<String>, pub active: bool, pub minimized: bool }
pub fn list_windows() -> Vec<WindowInfo> { vec![] }
pub fn focus_window(_: isize) {}
pub fn close_window(_: isize) {}
pub fn press_start() {}

#[derive(Serialize)]
pub struct Volume { pub level: f32, pub muted: bool }
pub fn get_volume() -> Option<Volume> { None }
pub fn set_volume(_: Option<f32>, _: Option<bool>) {}

#[derive(Serialize)]
pub struct Media { pub title: String, pub artist: String, pub playing: bool, pub source: String }
pub fn get_media() -> Option<Media> { None }
pub fn media_action(_: &str) {}

#[derive(Serialize)]
pub struct Desktops { pub count: u32, pub current: u32, pub names: Vec<String> }
pub fn get_desktops() -> Option<Desktops> { None }
pub fn switch_desktop(_: u32) {}
