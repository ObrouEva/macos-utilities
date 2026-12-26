//! What Tauri does not cover: a floating panel that takes clicks without taking
//! focus, placement by monitor, and the transition sound.

use objc2::rc::Retained;
use objc2::runtime::AnyObject;
use objc2::{AllocAnyThread, MainThreadMarker, MainThreadOnly, define_class, msg_send};
use objc2_app_kit::{
    NSApplication, NSBackingStoreType, NSColor, NSEvent, NSFloatingWindowLevel, NSPanel, NSScreen, NSSound, NSView,
    NSWindow, NSWindowAnimationBehavior, NSWindowButton, NSWindowCollectionBehavior, NSWindowStyleMask,
    NSWindowTitleVisibility,
};
use objc2_foundation::{NSActivityOptions, NSData, NSNumber, NSPoint, NSProcessInfo, NSRect, NSSize, NSString, ns_string};
use serde::{Deserialize, Serialize};
use std::cell::RefCell;
use std::sync::atomic::{AtomicBool, Ordering};
use tauri::WebviewWindow;

/// The panel may only become the key window while text is being edited in it.
static TYPING: AtomicBool = AtomicBool::new(false);

define_class!(
    #[unsafe(super(NSPanel))]
    #[thread_kind = MainThreadOnly]
    #[name = "SessionPanel"]
    struct SessionPanel;

    impl SessionPanel {
        #[unsafe(method(canBecomeKeyWindow))]
        fn can_become_key(&self) -> bool { TYPING.load(Ordering::Relaxed) }
        #[unsafe(method(canBecomeMainWindow))]
        fn can_become_main(&self) -> bool { false }
        /// Esc leaves a text field; a standard panel would also close.
        #[unsafe(method(cancelOperation:))]
        fn cancel(&self, _sender: Option<&AnyObject>) {}
        #[unsafe(method(resignKeyWindow))]
        fn resign_key(&self) {
            let _: () = unsafe { msg_send![super(self), resignKeyWindow] };
            TYPING.store(false, Ordering::Relaxed);
        }
    }
);

thread_local! { static PANEL: RefCell<Option<Retained<NSPanel>>> = const { RefCell::new(None) }; }
pub fn panel() -> Option<Retained<NSPanel>> { PANEL.with_borrow(Clone::clone) }

pub fn native(window: &WebviewWindow) -> Option<Retained<NSWindow>> {
    // SAFETY: Tauri returns its live NSWindow; retaining keeps it valid.
    unsafe { Retained::retain(window.ns_window().ok()?.cast()) }
}

/// Move a web view into a panel of its own: Tauri has no window that can be
/// clicked while another app stays active.
pub fn make_panel(mtm: MainThreadMarker, view: &NSView, size: (f64, f64), min: (f64, f64), shade: f64) {
    let style = NSWindowStyleMask::Titled | NSWindowStyleMask::Resizable
        | NSWindowStyleMask::FullSizeContentView | NSWindowStyleMask::NonactivatingPanel;
    let area = NSRect::new(NSPoint::new(0., 0.), NSSize::new(size.0, size.1));
    let this = SessionPanel::alloc(mtm).set_ivars(());
    // SAFETY: this is NSPanel's designated initialiser.
    let w: Retained<SessionPanel> = unsafe {
        msg_send![super(this), initWithContentRect: area, styleMask: style, backing: NSBackingStoreType::Buffered, defer: false]
    };
    let w: Retained<NSPanel> = Retained::into_super(w);
    unsafe { w.setReleasedWhenClosed(false) };
    w.setTitle(ns_string!("SESSION"));
    w.setTitleVisibility(NSWindowTitleVisibility::Hidden);
    w.setTitlebarAppearsTransparent(true);
    w.setBackgroundColor(Some(&NSColor::colorWithSRGBRed_green_blue_alpha(shade, shade, shade, 1.)));
    w.setContentMinSize(NSSize::new(min.0, min.1));
    // Moved by the widget itself, see `drag_widget`.
    w.setMovable(false);
    w.setLevel(NSFloatingWindowLevel);
    w.setCollectionBehavior(
        NSWindowCollectionBehavior::CanJoinAllSpaces
            | NSWindowCollectionBehavior::FullScreenAuxiliary
            | NSWindowCollectionBehavior::IgnoresCycle,
    );
    w.setAnimationBehavior(NSWindowAnimationBehavior::None);
    w.setHidesOnDeactivate(false);
    w.setCanHide(false);
    for b in [NSWindowButton::CloseButton, NSWindowButton::MiniaturizeButton, NSWindowButton::ZoomButton] {
        if let Some(b) = w.standardWindowButton(b) { b.setHidden(true) }
    }
    w.setContentView(Some(view));
    PANEL.set(Some(w));
}

/// Take the keyboard for text entry.
pub fn take_keyboard(w: &NSWindow) {
    TYPING.store(true, Ordering::Relaxed);
    w.makeKeyWindow();
}
/// Hand the keyboard back to the app being used. macOS only moves it when the
/// panel leaves the screen, so it does, and returns at once.
pub fn release_keyboard(w: &NSWindow) {
    if TYPING.swap(false, Ordering::Relaxed) && w.isKeyWindow() {
        w.orderOut(None);
        w.orderFrontRegardless();
    }
}
pub fn is_active(mtm: MainThreadMarker) -> bool { NSApplication::sharedApplication(mtm).isActive() }
pub fn unhide_quietly(mtm: MainThreadMarker) { NSApplication::sharedApplication(mtm).unhideWithoutActivation() }

pub fn hide_panel(w: &NSWindow) {
    release_keyboard(w);
    w.orderOut(None);
}

// --- monitors (AppKit points, origin at the bottom left of the main screen) ---

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct Frame { pub x: f64, pub y: f64, pub w: f64, pub h: f64 }

impl From<NSRect> for Frame {
    fn from(r: NSRect) -> Self { Frame { x: r.origin.x, y: r.origin.y, w: r.size.width, h: r.size.height } }
}
impl Frame {
    fn rect(self) -> NSRect { NSRect::new(NSPoint::new(self.x, self.y), NSSize::new(self.w, self.h)) }
    /// Moved, and shrunk if need be, to lie entirely inside `area`.
    pub fn within(self, area: Frame) -> Frame {
        let (w, h) = (self.w.min(area.w), self.h.min(area.h));
        Frame { x: self.x.clamp(area.x, area.x + area.w - w), y: self.y.clamp(area.y, area.y + area.h - h), w, h }
    }
    pub fn centre_in(self, area: Frame) -> bool {
        let (x, y) = (self.x + self.w / 2., self.y + self.h / 2.);
        x >= area.x && x < area.x + area.w && y >= area.y && y < area.y + area.h
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Screen { pub visible: Frame, built_in: bool }

/// Monitors from left to right. A laptop's own display is left out as soon as
/// an external one is connected.
pub fn screens(mtm: MainThreadMarker) -> Vec<Screen> {
    let mut all: Vec<Screen> = NSScreen::screens(mtm).iter().map(|s| {
        let id = s.deviceDescription().objectForKey(ns_string!("NSScreenNumber"))
            .and_then(|n| n.downcast::<NSNumber>().ok()).map_or(0, |n| n.unsignedIntValue());
        Screen { visible: s.visibleFrame().into(), built_in: objc2_core_graphics::CGDisplayIsBuiltin(id) }
    }).collect();
    if all.iter().any(|s| !s.built_in) { all.retain(|s| !s.built_in) }
    all.sort_by(|a, b| a.visible.x.total_cmp(&b.visible.x));
    all
}
pub fn main_visible(mtm: MainThreadMarker) -> Option<Frame> { Some(NSScreen::mainScreen(mtm)?.visibleFrame().into()) }

pub fn frame(w: &NSWindow) -> Frame { w.frame().into() }
pub fn set_frame(w: &NSWindow, f: Frame) { w.setFrame_display(f.rect(), true) }
pub fn is_fullscreen(w: &NSWindow) -> bool { w.styleMask().contains(NSWindowStyleMask::FullScreen) }
pub fn mouse() -> NSPoint { NSEvent::mouseLocation() }
pub fn mouse_down() -> bool { NSEvent::pressedMouseButtons() != 0 }

/// Without this, macOS slows the clock of an app whose windows are hidden.
pub fn stay_awake_in_background() {
    let reason = NSString::from_str("Session timer");
    let token = NSProcessInfo::processInfo()
        .beginActivityWithOptions_reason(NSActivityOptions::UserInitiatedAllowingIdleSystemSleep, &reason);
    std::mem::forget(token);
}

// --- sound ---

thread_local! { static CHIME: RefCell<Option<Retained<NSSound>>> = const { RefCell::new(None) }; }

/// Two soft sine notes. Must be called on the main thread.
pub fn chime() {
    CHIME.with_borrow_mut(|sound| {
        if sound.is_none() {
            *sound = NSSound::initWithData(NSSound::alloc(), &NSData::with_bytes(&chime_wav()));
        }
        if let Some(s) = sound { s.stop(); s.play(); }
    });
}

fn chime_wav() -> Vec<u8> {
    const RATE: u32 = 44_100;
    let note = |t: f64, hz: f64| if t < 0. { 0. } else {
        (t / 0.03).min(1.) * (-t * 3.4).exp() * (t * hz * std::f64::consts::TAU).sin()
    };
    let samples: Vec<u8> = (0..RATE * 2).flat_map(|i| {
        let t = f64::from(i) / f64::from(RATE);
        let fade = ((2. - t) / 0.2).min(1.);
        let v = (note(t, 528.) + note(t - 0.22, 792.)) * fade * 0.09;
        ((v * f64::from(i16::MAX)) as i16).to_le_bytes()
    }).collect();
    let size = samples.len() as u32;
    let mut wav = Vec::with_capacity(44 + samples.len());
    wav.extend(b"RIFF"); wav.extend((36 + size).to_le_bytes()); wav.extend(b"WAVEfmt ");
    wav.extend(16u32.to_le_bytes()); wav.extend(1u16.to_le_bytes()); wav.extend(1u16.to_le_bytes());
    wav.extend(RATE.to_le_bytes()); wav.extend((RATE * 2).to_le_bytes());
    wav.extend(2u16.to_le_bytes()); wav.extend(16u16.to_le_bytes());
    wav.extend(b"data"); wav.extend(size.to_le_bytes()); wav.extend(samples);
    wav
}
