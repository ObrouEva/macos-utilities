//! Three views, two windows. The widget lives on the left monitor; the
//! dashboard (which also holds the archive) opens wherever it was left.
//! Everything here runs on the main thread.

use crate::mac::{self, Frame};
use crate::{App, Shared};
use objc2::MainThreadMarker;
use objc2::rc::Retained;
use objc2_app_kit::NSWindow;
use serde::{Deserialize, Serialize};
use std::cell::RefCell;
use std::sync::atomic::{AtomicBool, Ordering};
use tauri::window::Color;
use tauri::{AppHandle, Emitter, Manager, TitleBarStyle, WebviewUrl, WebviewWindow, WebviewWindowBuilder, WindowEvent};

const MARGIN: f64 = 16.;
static MOVED: AtomicBool = AtomicBool::new(false);

#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Mode { #[default] Dashboard, Widget }

/// Offset from the top left corner of the left monitor.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
struct Anchor { dx: f64, dy: f64, w: f64, h: f64 }

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
#[serde(default)]
pub struct Layout { mode: Mode, widget: Option<Anchor>, main: Option<Frame> }

fn window(app: &AppHandle, label: &str) -> Option<(WebviewWindow, Retained<NSWindow>)> {
    let w = app.get_webview_window(label)?;
    let n = mac::native(&w)?;
    Some((w, n))
}
fn layout(app: &AppHandle) -> Layout { app.state::<Shared>().lock().layout.clone() }
fn update(app: &AppHandle, f: impl FnOnce(&mut Layout)) {
    let shared = app.state::<Shared>();
    let App { layout, db, .. } = &mut *shared.lock();
    f(layout);
    if let Err(e) = db.set_meta("layout", layout) { eprintln!("could not save the window layout: {e}") }
}

pub fn build(app: &AppHandle) -> tauri::Result<()> {
    let main = WebviewWindowBuilder::new(app, "main", WebviewUrl::App("index.html".into()))
        .title("SESSION").inner_size(1360., 940.).min_inner_size(820., 600.)
        .title_bar_style(TitleBarStyle::Overlay).hidden_title(true)
        .background_color(Color(0x10, 0x11, 0x10, 255)).visible(false).build()?;
    // This window is never shown: it only lends its web view to the panel.
    let host = WebviewWindowBuilder::new(app, "widget", WebviewUrl::App("widget.html".into()))
        .inner_size(620., 320.).accept_first_mouse(true).focused(false).visible(false)
        .background_color(Color(0x17, 0x17, 0x17, 255)).build()?;
    host.with_webview(|view| {
        let Some(mtm) = MainThreadMarker::new() else { return };
        // SAFETY: a WKWebView is an NSView, alive for as long as its window.
        let view = unsafe { &*view.inner().cast::<objc2_app_kit::NSView>() };
        mac::make_panel(mtm, view, (620., 320.), (440., 210.), f64::from(0x17) / 255.);
    })?;

    let handle = app.clone();
    main.on_window_event(move |e| match e {
        WindowEvent::CloseRequested { api, .. } => { api.prevent_close(); hide_main(&handle, |_| {}) }
        WindowEvent::Moved(_) | WindowEvent::Resized(_) => MOVED.store(true, Ordering::Relaxed),
        _ => {}
    });
    Ok(())
}

// --- placement ---

pub fn place_widget(app: &AppHandle) {
    let Some(mtm) = MainThreadMarker::new() else { return };
    let (Some(n), Some(left)) = (mac::panel(), mac::screens(mtm).first().copied()) else { return };
    let now = mac::frame(&n);
    let a = layout(app).widget.unwrap_or(Anchor { dx: MARGIN, dy: MARGIN, w: now.w, h: now.h });
    let v = left.visible;
    mac::set_frame(&n, Frame { x: v.x + a.dx, y: v.y + v.h - a.dy - a.h, w: a.w, h: a.h }.within(v));
}

/// Where the dashboard was left, or on the monitor chosen in Settings.
pub fn place_main(app: &AppHandle) {
    let Some(mtm) = MainThreadMarker::new() else { return };
    let Some((_, n)) = window(app, "main") else { return };
    let all = mac::screens(mtm);
    let saved = layout(app).main;
    let current = saved.unwrap_or(mac::frame(&n));
    let home = all.iter().find(|s| saved.is_some() && current.centre_in(s.visible)).copied();
    let wanted = app.state::<Shared>().lock().settings.dashboard_on.clone();
    let target = match wanted.as_str() {
        "left" => all.first().copied(),
        "right" => all.last().copied(),
        _ => home,
    };
    let Some(area) = target.map(|s| s.visible).or(mac::main_visible(mtm)) else { return };
    let f = match home {
        Some(h) => Frame { x: current.x - h.visible.x + area.x, y: current.y - h.visible.y + area.y, ..current },
        None => Frame { x: area.x + (area.w - current.w) / 2., y: area.y + (area.h - current.h) / 2., ..current },
    };
    mac::set_frame(&n, f.within(area));
}

/// Called twice a second: remembers a finished move, and puts the widget back
/// on the left monitor if it was dropped elsewhere or the monitors changed.
pub fn settle(app: &AppHandle) {
    thread_local! { static SCREENS: RefCell<Vec<mac::Screen>> = const { RefCell::new(vec![]) }; }
    let Some(mtm) = MainThreadMarker::new() else { return };
    let all = mac::screens(mtm);
    let changed = SCREENS.with_borrow_mut(|s| {
        let changed = !s.is_empty() && *s != all;
        s.clone_from(&all);
        changed
    });
    if changed {
        // macOS shuffles windows when a monitor comes or goes: not a move of ours.
        place_widget(app);
        MOVED.store(false, Ordering::Relaxed);
        return;
    }
    if mac::mouse_down() { return }
    let (Some(w), Some((_, m)), Some(left)) = (mac::panel(), window(app, "main"), all.first()) else { return };
    if w.isVisible() {
        let (f, v) = (mac::frame(&w), left.visible);
        let kept = f.within(v);
        if kept != f { mac::set_frame(&w, kept) }
        let anchor = Anchor { dx: kept.x - v.x, dy: v.y + v.h - kept.y - kept.h, w: kept.w, h: kept.h };
        if layout(app).widget != Some(anchor) { update(app, |l| l.widget = Some(anchor)) }
    }
    if MOVED.swap(false, Ordering::Relaxed) && m.isVisible() && !m.isMiniaturized() && !mac::is_fullscreen(&m) {
        update(app, |l| l.main = Some(mac::frame(&m)));
    }
}

/// Follow the mouse until it is released, without leaving the left monitor.
/// The system's own window dragging would tile the widget at a screen edge.
pub fn drag_widget(app: &AppHandle) {
    let Some(mtm) = MainThreadMarker::new() else { return };
    let (Some(n), Some(left)) = (mac::panel(), mac::screens(mtm).first().copied()) else { return };
    drag_step(app, mac::frame(&n), mac::mouse(), left.visible);
}
fn drag_step(app: &AppHandle, from: Frame, grabbed: objc2_foundation::NSPoint, area: Frame) {
    if !mac::mouse_down() { return }
    let Some(n) = mac::panel() else { return };
    let m = mac::mouse();
    mac::set_frame(&n, Frame { x: from.x + m.x - grabbed.x, y: from.y + m.y - grabbed.y, ..from }.within(area));
    later(app, 8, move |app| drag_step(app, from, grabbed, area));
}

// --- switching ---

pub fn show_dashboard(app: &AppHandle, view: Option<&str>) {
    let Some((w, n)) = window(app, "main") else { return };
    let _ = app.show();
    if !n.isVisible() && !n.isMiniaturized() { place_main(app) }
    let _ = w.unminimize();
    let _ = w.show();
    let _ = w.set_focus();
    if let Some(v) = view { let _ = w.emit("view", v); }
    let keep = app.state::<Shared>().lock().settings.keep_widget;
    if let Some(p) = mac::panel() {
        if keep {
            if !p.isVisible() { place_widget(app) }
            p.orderFrontRegardless();
        } else {
            mac::hide_panel(&p);
        }
    }
    update(app, |l| l.mode = Mode::Dashboard);
}

pub fn show_widget(app: &AppHandle) {
    update(app, |l| l.mode = Mode::Widget);
    hide_main(app, |app| {
        place_widget(app);
        yield_focus(app);
        if let Some(p) = mac::panel() { p.orderFrontRegardless() }
    });
}

/// A full-screen window has to leave its Space before it can be hidden.
fn hide_main(app: &AppHandle, then: impl FnOnce(&AppHandle) + Send + 'static) {
    let Some((w, n)) = window(app, "main") else { return };
    if !mac::is_fullscreen(&n) {
        n.orderOut(None);
        return then(app);
    }
    let _ = w.set_fullscreen(false);
    later(app, 1000, |app| {
        if let Some((_, n)) = window(app, "main") { n.orderOut(None) }
        then(app);
    });
}
fn later(app: &AppHandle, ms: u64, f: impl FnOnce(&AppHandle) + Send + 'static) {
    let app = app.clone();
    std::thread::spawn(move || {
        std::thread::sleep(std::time::Duration::from_millis(ms));
        let handle = app.clone();
        let _ = app.run_on_main_thread(move || f(&handle));
    });
}
/// Give focus back to whatever was in use before SESSION. Hiding the app does
/// that; it is unhidden at once, since its panel is still in use.
fn yield_focus(app: &AppHandle) {
    if !MainThreadMarker::new().is_some_and(mac::is_active) { return }
    let _ = app.hide();
    unhide_when_inactive(app, 40);
}
fn unhide_when_inactive(app: &AppHandle, tries: u32) {
    later(app, 50, move |app| {
        let Some(mtm) = MainThreadMarker::new() else { return };
        if mac::is_active(mtm) && tries > 0 { unhide_when_inactive(app, tries - 1) } else { mac::unhide_quietly(mtm) }
    });
}

pub fn hide_all(app: &AppHandle) {
    if let Some(p) = mac::panel() { mac::hide_panel(&p) }
    hide_main(app, yield_focus);
}
pub fn restore(app: &AppHandle) {
    match layout(app).mode { Mode::Dashboard => show_dashboard(app, None), Mode::Widget => show_widget(app) }
}
/// macOS activates an app some time after it starts, even if all it shows is
/// the widget.
pub fn launched(app: &AppHandle) {
    restore(app);
    if layout(app).mode == Mode::Widget { later(app, 400, yield_focus) }
}
pub fn anything_visible(app: &AppHandle) -> bool {
    window(app, "main").is_some_and(|(_, n)| n.isVisible()) || mac::panel().is_some_and(|p| p.isVisible())
}
pub fn toggle_hidden(app: &AppHandle) {
    if anything_visible(app) { hide_all(app) } else { restore(app) }
}
pub fn set_typing(on: bool) {
    if let Some(p) = mac::panel() { if on { mac::take_keyboard(&p) } else { mac::release_keyboard(&p) } }
}
