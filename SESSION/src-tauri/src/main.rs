//! SESSION. This process owns the only timer and the only checklist; every
//! window is a view that sends actions and receives changes.

mod mac;
mod windows;

use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use session_core::action::Action;
use session_core::db::Db;
use session_core::engine::{Backup, Engine, Ms, Store, day_start};
use std::sync::{Mutex, MutexGuard};
use std::time::{Duration, SystemTime, UNIX_EPOCH};
use tauri::{AppHandle, Emitter, Manager, RunEvent, State};
use tauri_plugin_dialog::DialogExt;
use tauri_plugin_global_shortcut::{GlobalShortcutExt, ShortcutState};
use windows::Layout;

#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
struct Settings {
    sound: bool,
    shortcut: String,
    shortcut_label: String,
    keep_widget: bool,
    /// "last", "left" or "right"
    dashboard_on: String,
}
impl Default for Settings {
    fn default() -> Self {
        Settings {
            sound: true, shortcut: "Control+Alt+KeyS".into(), shortcut_label: "⌃⌥S".into(),
            keep_widget: false, dashboard_on: "last".into(),
        }
    }
}

struct App {
    db: Db,
    engine: Engine,
    settings: Settings,
    layout: Layout,
    last_tick: Ms,
    last_beat: Ms,
    /// Someone in the middle of writing an intention keeps it across a boundary.
    last_intention: Ms,
}
struct Shared(Mutex<App>);
impl Shared {
    fn lock(&self) -> MutexGuard<'_, App> { self.0.lock().unwrap_or_else(|e| e.into_inner()) }
}

#[derive(Clone, Serialize)]
struct Change { store: Store, id: String, record: Option<Value> }

fn now() -> Ms { SystemTime::now().duration_since(UNIX_EPOCH).map_or(0, |d| d.as_millis() as Ms) }

impl App {
    /// Bring the clock up to date. True when a session has just ended.
    fn settle(&mut self, now: Ms) -> bool {
        if self.last_tick > 0 { self.engine.note_absence(self.last_tick, now) }
        let new_day = day_start(self.last_tick) != day_start(now);
        self.last_tick = now;
        let boundaries = self.engine.advance(now, now - self.last_intention < 10_000);
        if new_day { self.engine.new_day(now) }
        boundaries.last().is_some_and(|at| now - at < 5_000)
    }
    /// Save, and return what changed. If saving fails, go back to what is on
    /// disk: the screen never shows something that would be lost.
    fn commit(&mut self) -> Result<Vec<Change>, String> {
        let dirty = self.engine.take_dirty();
        if dirty.is_empty() { return Ok(vec![]) }
        if let Err(e) = self.db.save(&self.engine, &dirty) {
            if let Ok(saved) = self.db.load() { self.engine = saved }
            return Err(format!("Could not save: {e}"));
        }
        Ok(dirty.into_iter().map(|(store, id)| Change { store, record: self.engine.record(store, &id), id }).collect())
    }
}

/// The one path for every change, whichever window or clock it comes from.
fn apply(app: &AppHandle, change: impl FnOnce(&mut App, Ms) -> Result<(), String>) -> Result<(), String> {
    let shared = app.state::<Shared>();
    let mut s = shared.lock();
    let t = now();
    let ended = s.settle(t);
    let done = change(&mut s, t);
    let saved = s.commit();
    if ended && s.settings.sound { let _ = app.run_on_main_thread(mac::chime); }
    // Emitted under the lock, so that windows receive changes in order.
    match saved {
        Ok(changes) => {
            if !changes.is_empty() { let _ = app.emit("changes", changes); }
            done
        }
        Err(e) => { let _ = app.emit("reload", ()); Err(e) }
    }
}

#[tauri::command]
fn act(app: AppHandle, action: Action) -> Result<(), String> {
    apply(&app, |s, t| {
        if matches!(action, Action::SetIntention { .. }) { s.last_intention = t }
        s.engine.act(action, t);
        Ok(())
    })
}

#[tauri::command]
fn snapshot(shared: State<Shared>) -> Value {
    let s = shared.lock();
    json!({
        "sessions": s.engine.sessions.values().collect::<Vec<_>>(),
        "tasks": s.engine.tasks.values().collect::<Vec<_>>(),
        "notes": s.engine.notes.values().collect::<Vec<_>>(),
        "state": s.engine.state,
        "settings": s.settings,
    })
}

#[tauri::command]
fn set_settings(app: AppHandle, settings: Settings) -> Result<(), String> {
    let shared = app.state::<Shared>();
    let old = shared.lock().settings.clone();
    if old.shortcut != settings.shortcut {
        let keys = app.global_shortcut();
        keys.register(settings.shortcut.as_str()).map_err(|_| "That shortcut is not available.".to_owned())?;
        let _ = keys.unregister(old.shortcut.as_str());
    }
    {
        let mut s = shared.lock();
        s.db.set_meta("settings", &settings).map_err(|e| e.to_string())?;
        s.settings = settings.clone();
    }
    let _ = app.emit("settings", &settings);
    let handle = app.clone();
    app.run_on_main_thread(move || {
        if old.dashboard_on != settings.dashboard_on { windows::place_main(&handle) }
        if old.keep_widget != settings.keep_widget { windows::show_dashboard(&handle, None) }
        if settings.sound && !old.sound { mac::chime() }
    }).map_err(|e| e.to_string())
}

#[tauri::command]
fn show(app: AppHandle, view: String) -> tauri::Result<()> {
    let handle = app.clone();
    app.run_on_main_thread(move || match view.as_str() {
        "widget" => windows::show_widget(&handle),
        "hidden" => windows::hide_all(&handle),
        v => windows::show_dashboard(&handle, Some(v)),
    })
}

#[tauri::command]
fn typing(app: AppHandle, on: bool) -> tauri::Result<()> {
    app.run_on_main_thread(move || windows::set_typing(on))
}

#[tauri::command]
fn drag_widget(app: AppHandle) -> tauri::Result<()> {
    let handle = app.clone();
    app.run_on_main_thread(move || windows::drag_widget(&handle))
}

#[tauri::command]
async fn export_backup(app: AppHandle, name: String) -> Result<bool, String> {
    let picked = app.dialog().file().set_file_name(name).add_filter("JSON", &["json"]).blocking_save_file();
    let Some(path) = picked else { return Ok(false) };
    let data = app.state::<Shared>().lock().engine.export(now());
    let text = serde_json::to_string_pretty(&data).map_err(|e| e.to_string())?;
    std::fs::write(path.into_path().map_err(|e| e.to_string())?, text).map_err(|e| e.to_string())?;
    Ok(true)
}

#[tauri::command]
async fn import_backup(app: AppHandle) -> Result<bool, String> {
    let picked = app.dialog().file().add_filter("JSON", &["json"]).blocking_pick_file();
    let Some(path) = picked else { return Ok(false) };
    let text = std::fs::read_to_string(path.into_path().map_err(|e| e.to_string())?).map_err(|e| e.to_string())?;
    let data: Backup = serde_json::from_str(&text).map_err(|_| "This file is not a SESSION backup.".to_owned())?;
    apply(&app, |s, _| s.engine.import(data))?;
    Ok(true)
}

/// When SESSION was last alive, to measure an absence after a quit or a crash.
fn beat(app: &AppHandle) {
    let shared = app.state::<Shared>();
    let mut s = shared.lock();
    s.last_beat = s.last_tick;
    let _ = s.db.set_meta("lastSeen", &s.last_tick);
}

fn run_clock(app: AppHandle) {
    std::thread::spawn(move || loop {
        for _ in 0..2 {
            std::thread::sleep(Duration::from_millis(250));
            if let Err(e) = apply(&app, |_, _| Ok(())) { eprintln!("{e}") }
        }
        let due = {
            let shared = app.state::<Shared>();
            let s = shared.lock();
            s.engine.running() && (s.last_tick - s.last_beat).abs() > 15_000
        };
        if due { beat(&app) }
        let handle = app.clone();
        let _ = app.run_on_main_thread(move || windows::settle(&handle));
    });
}

fn setup(app: &AppHandle) -> Result<(), Box<dyn std::error::Error>> {
    // SESSION_DATA points a development copy at its own data.
    let dir = match std::env::var_os("SESSION_DATA") {
        Some(d) => d.into(),
        None => app.path().app_data_dir()?,
    };
    std::fs::create_dir_all(&dir)?;
    // Two processes must never run the clock on the same data.
    let lock = std::fs::File::create(dir.join("lock"))?;
    if lock.try_lock().is_err() { std::process::exit(0) }
    std::mem::forget(lock);

    let db = Db::open(&dir.join("session.db"))?;
    let engine = db.load()?;
    let last_tick = db.meta("lastSeen").unwrap_or(0);
    let settings: Settings = db.meta("settings").unwrap_or_default();
    let layout = db.meta("layout").unwrap_or_default();
    let shortcut = settings.shortcut.clone();
    app.manage(Shared(Mutex::new(App { db, engine, settings, layout, last_tick, last_beat: 0, last_intention: 0 })));
    if let Err(e) = apply(app, |_, _| Ok(())) { eprintln!("{e}") }

    if let Err(e) = app.global_shortcut().register(shortcut.as_str()) { eprintln!("shortcut unavailable: {e}") }
    mac::stay_awake_in_background();
    windows::build(app)?;
    windows::launched(app);
    run_clock(app.clone());
    Ok(())
}

fn main() {
    tauri::Builder::default()
        .plugin(tauri_plugin_dialog::init())
        .plugin(tauri_plugin_global_shortcut::Builder::new().with_handler(|app, _, event| {
            if event.state() == ShortcutState::Pressed {
                let handle = app.clone();
                let _ = app.run_on_main_thread(move || windows::toggle_hidden(&handle));
            }
        }).build())
        .invoke_handler(tauri::generate_handler![act, snapshot, set_settings, show, typing, drag_widget, export_backup, import_backup])
        .setup(|app| setup(app.handle()).map_err(Into::into))
        .build(tauri::generate_context!())
        .expect("SESSION could not start")
        .run(|app, event| match event {
            // The Dock icon: bring back what was hidden, or open the dashboard.
            RunEvent::Reopen { .. } => {
                if windows::anything_visible(app) { windows::show_dashboard(app, None) } else { windows::restore(app) }
            }
            RunEvent::Exit => beat(app),
            _ => {}
        });
}
