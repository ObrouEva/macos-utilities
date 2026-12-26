//! All the rules of SESSION, with no window and no storage.
//!
//! Time is never "counted". A session stores the timestamps between which the
//! timer ran (segments), and every duration is derived from them, so nothing
//! can drift and paused time cannot leak in.

use chrono::{Days, Local, NaiveTime, TimeZone};
use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, HashSet};

pub type Ms = i64;
pub const MIN: Ms = 60_000;
pub const SLOT: Ms = 30 * MIN;
pub const GAP: Ms = 10 * MIN;

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Kind { Active, Complete, Partial }

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Session {
    pub id: String,
    pub number: u32,
    pub started_at: Ms,
    pub ended_at: Option<Ms>,
    pub kind: Kind,
    pub segments: Vec<(Ms, Option<Ms>)>,
    #[serde(default)]
    pub intention: String,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Task {
    pub id: String,
    pub text: String,
    pub created_at: Ms,
    pub order: i64,
    pub completed_at: Option<Ms>,
    pub session_id: Option<String>,
    pub archived_at: Option<Ms>,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Note {
    pub id: String,
    pub text: String,
    pub created_at: Ms,
    pub session_id: Option<String>,
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct Streak { pub start: Ms, pub end: Option<Ms> }
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct Absence { pub from: Ms, pub to: Ms }

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct State {
    pub current_id: Option<String>,
    pub streak: Option<Streak>,
    pub gap: Option<Absence>,
    /// Written before a session exists; the next one takes it.
    pub intention: String,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Store { Sessions, Tasks, Notes, State }

#[derive(Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Backup {
    pub app: String,
    pub version: u32,
    pub exported_at: Ms,
    pub sessions: Vec<Session>,
    pub tasks: Vec<Task>,
    pub notes: Vec<Note>,
}

#[derive(Default)]
pub struct Engine {
    pub sessions: BTreeMap<String, Session>,
    pub tasks: BTreeMap<String, Task>,
    pub notes: BTreeMap<String, Note>,
    pub state: State,
    dirty: HashSet<(Store, String)>,
}

fn new_id() -> String { uuid::Uuid::new_v4().to_string() }

pub fn day_start(ts: Ms) -> Ms {
    let Some(t) = Local.timestamp_millis_opt(ts).single() else { return ts };
    local_midnight(t.date_naive())
}
pub fn next_day(ts: Ms) -> Ms {
    let Some(t) = Local.timestamp_millis_opt(ts).single() else { return ts };
    local_midnight(t.date_naive() + Days::new(1))
}
fn local_midnight(date: chrono::NaiveDate) -> Ms {
    // Some zones skip midnight when the clocks change: take the first instant that exists.
    (0..180).find_map(|m| {
        let t = date.and_time(NaiveTime::from_hms_opt(m / 60, m % 60, 0)?);
        Local.from_local_datetime(&t).earliest()
    }).map_or(0, |t| t.timestamp_millis())
}

impl Session {
    pub fn focus(&self, now: Ms) -> Ms {
        self.segments.iter().map(|(a, b)| (b.unwrap_or(now) - a).max(0)).sum()
    }
    pub fn running(&self) -> bool { matches!(self.segments.last(), Some((_, None))) }
    fn last_stop(&self, fallback: Ms) -> Ms { self.segments.last().and_then(|s| s.1).unwrap_or(fallback) }
}

impl Engine {
    pub fn new(sessions: Vec<Session>, tasks: Vec<Task>, notes: Vec<Note>, state: State) -> Self {
        Engine {
            sessions: sessions.into_iter().map(|x| (x.id.clone(), x)).collect(),
            tasks: tasks.into_iter().map(|x| (x.id.clone(), x)).collect(),
            notes: notes.into_iter().map(|x| (x.id.clone(), x)).collect(),
            state,
            dirty: HashSet::new(),
        }
    }

    // --- change tracking: everything one action touched is saved together ---
    fn touch(&mut self, store: Store, id: &str) { self.dirty.insert((store, id.to_owned())); }
    fn touch_state(&mut self) { self.touch(Store::State, "state"); }
    pub fn take_dirty(&mut self) -> Vec<(Store, String)> { self.dirty.drain().collect() }
    pub fn record(&self, store: Store, id: &str) -> Option<serde_json::Value> {
        fn json<T: Serialize>(x: Option<&T>) -> Option<serde_json::Value> {
            x.and_then(|x| serde_json::to_value(x).ok())
        }
        match store {
            Store::Sessions => json(self.sessions.get(id)),
            Store::Tasks => json(self.tasks.get(id)),
            Store::Notes => json(self.notes.get(id)),
            Store::State => json(Some(&self.state)),
        }
    }

    // --- timer ---
    pub fn current(&self) -> Option<&Session> { self.sessions.get(self.state.current_id.as_ref()?) }
    pub fn running(&self) -> bool { self.current().is_some_and(Session::running) }
    fn edit_current(&mut self, f: impl FnOnce(&mut Session)) {
        let Some(id) = self.state.current_id.clone() else { return };
        if let Some(s) = self.sessions.get_mut(&id) { f(s); self.touch(Store::Sessions, &id); }
    }

    fn open(&mut self, at: Ms, segments: Vec<(Ms, Option<Ms>)>, intention: String) -> String {
        let day = day_start(at);
        let number = self.sessions.values().filter(|s| day_start(s.started_at) == day)
            .map(|s| s.number).max().unwrap_or(0) + 1;
        let id = new_id();
        self.sessions.insert(id.clone(), Session {
            id: id.clone(), number, started_at: at, ended_at: None, kind: Kind::Active, segments, intention,
        });
        self.state.current_id = Some(id.clone());
        self.touch(Store::Sessions, &id);
        self.touch_state();
        id
    }

    fn close(&mut self, id: &str, at: Ms, kind: Kind, archive_up_to: Ms) {
        if let Some(s) = self.sessions.get_mut(id) { s.ended_at = Some(at); s.kind = kind; }
        self.touch(Store::Sessions, id);
        self.archive(archive_up_to, archive_up_to);
    }
    fn archive(&mut self, done_by: Ms, at: Ms) {
        let mut touched = vec![];
        for t in self.tasks.values_mut() {
            if t.archived_at.is_none() && t.completed_at.is_some_and(|c| c <= done_by) {
                t.archived_at = Some(at);
                touched.push(t.id.clone());
            }
        }
        for id in touched { self.touch(Store::Tasks, &id); }
    }

    pub fn start(&mut self, now: Ms) {
        if self.current().is_some() { return self.resume(now) }
        let intention = std::mem::take(&mut self.state.intention);
        self.open(now, vec![(now, None)], intention);
        self.state.streak = Some(Streak { start: now, end: None });
        self.state.gap = None;
    }
    fn resume(&mut self, now: Ms) {
        if self.running() { return }
        self.edit_current(|s| s.segments.push((now, None)));
        self.state.streak = Some(Streak { start: now, end: None });
        self.touch_state();
    }
    pub fn pause(&mut self, now: Ms) {
        self.advance(now, false);
        if !self.running() { return }
        let mut seg = (now, now);
        self.edit_current(|s| if let Some(last) = s.segments.last_mut() {
            seg = (last.0, now.max(last.0));
            last.1 = Some(seg.1);
        });
        let start = self.state.streak.map_or(seg.0, |s| s.start);
        self.state.streak = Some(Streak { start, end: Some(seg.1) });
        self.touch_state();
    }
    pub fn end(&mut self, now: Ms) {
        self.pause(now);
        let Some(s) = self.current() else { return };
        // Ended while paused: the session stopped when the focus did.
        let (id, at) = (s.id.clone(), s.last_stop(now));
        self.close(&id, at, Kind::Partial, now);
        self.state.current_id = None;
        self.state.streak = None;
        self.touch_state();
    }

    /// Close every session whose 30 minutes are up. Each boundary falls on the
    /// exact instant 30:00 was reached, however late this is called.
    pub fn advance(&mut self, now: Ms, keep_intention: bool) -> Vec<Ms> {
        let mut boundaries = vec![];
        while let Some(s) = self.current() {
            let mut acc = 0;
            let Some((i, at)) = s.segments.iter().enumerate().find_map(|(i, (a, b))| {
                let length = (b.unwrap_or(now) - a).max(0);
                if acc + length >= SLOT { return Some((i, a + SLOT - acc)) }
                acc += length;
                None
            }) else { break };

            let id = s.id.clone();
            let intention = if keep_intention { s.intention.clone() } else { String::new() };
            let mut tail = s.segments[i..].to_vec();
            tail[0].0 = at;
            self.edit_current(|s| { s.segments.truncate(i + 1); s.segments[i].1 = Some(at); });
            self.close(&id, at, Kind::Complete, at);
            let next = self.open(at, tail, intention);
            self.reassign(|owner, when| owner == id && when > at, &next);
            boundaries.push(at);
        }
        boundaries
    }
    fn reassign(&mut self, matches: impl Fn(&str, Ms) -> bool, to: &str) {
        let mut touched = vec![];
        for t in self.tasks.values_mut() {
            if matches(t.session_id.as_deref().unwrap_or(""), t.completed_at.unwrap_or(0)) {
                t.session_id = Some(to.to_owned());
                touched.push((Store::Tasks, t.id.clone()));
            }
        }
        for n in self.notes.values_mut() {
            if matches(n.session_id.as_deref().unwrap_or(""), n.created_at) {
                n.session_id = Some(to.to_owned());
                touched.push((Store::Notes, n.id.clone()));
            }
        }
        self.dirty.extend(touched);
    }

    pub fn set_intention(&mut self, text: String) {
        if self.current().is_some() { self.edit_current(|s| s.intention = text) }
        else { self.state.intention = text; self.touch_state() }
    }

    // --- absence: the timer ran while SESSION was closed or the Mac asleep ---
    pub fn note_absence(&mut self, from: Ms, to: Ms) {
        if !self.running() || to - from < GAP { return }
        let since = self.current().and_then(|s| s.segments.last()).map_or(from, |s| s.0);
        let mut from = from.max(since);
        if to - from < GAP { return }
        // A sleeping Mac wakes briefly now and then: that is still one absence.
        if let Some(g) = self.state.gap { if from >= g.from && from - g.to < GAP { from = g.from } }
        self.state.gap = Some(Absence { from, to });
        self.touch_state();
    }
    pub fn keep_gap(&mut self) { self.state.gap = None; self.touch_state(); }

    /// Take the absence out of the record, as if the timer had been paused.
    pub fn discard_gap(&mut self, now: Ms) {
        let Some(Absence { from, to }) = self.state.gap.take() else { return };
        self.touch_state();
        let was_active = self.current().is_some();
        let mut chain: Vec<Session> = self.sessions.values()
            .filter(|s| s.ended_at.is_none_or(|e| e > from)).cloned().collect();
        chain.sort_by_key(|s| s.started_at);
        if chain.is_empty() { return }

        let mut segments = vec![];
        for (a, b) in chain.iter().flat_map(|s| s.segments.iter().copied()) {
            if a < from { segments.push((a, Some(b.unwrap_or(from).min(from)))) }
            if b.is_none_or(|b| b > to) { segments.push((a.max(to), b)) }
        }
        if segments.is_empty() { segments.push((from, Some(from))) }
        let rest = chain.split_off(1);
        let mut first = chain.remove(0);
        let id = first.id.clone();
        first.segments = segments;
        first.ended_at = None;
        first.kind = Kind::Active;
        if first.intention.is_empty() {
            first.intention = rest.iter().rev().map(|s| s.intention.clone()).find(|i| !i.is_empty()).unwrap_or_default();
        }
        self.sessions.insert(id.clone(), first);
        self.touch(Store::Sessions, &id);
        for s in &rest { self.sessions.remove(&s.id); self.touch(Store::Sessions, &s.id); }
        self.reassign(|owner, _| rest.iter().any(|s| s.id == owner), &id);
        let mut touched = vec![];
        for t in self.tasks.values_mut() {
            if t.archived_at.is_some_and(|a| a > from) { t.archived_at = None; touched.push(t.id.clone()); }
        }
        for t in touched { self.touch(Store::Tasks, &t); }

        self.state.current_id = Some(id);
        self.advance(now, false);
        if was_active {
            if let Some(s) = &mut self.state.streak { s.start = s.start.max(to) }
        } else if let Some(s) = self.current() {
            let (id, at) = (s.id.clone(), s.last_stop(now));
            self.close(&id, at, Kind::Partial, now);
            self.state.current_id = None;
            self.state.streak = None;
        }
    }

    // --- checklist ---
    /// The workspace: everything unfinished, plus what this session finished.
    pub fn checklist(&self) -> Vec<&Task> {
        let mut list: Vec<_> = self.tasks.values().filter(|t| t.archived_at.is_none()).collect();
        list.sort_by_key(|t| (t.order, t.created_at));
        list
    }
    pub fn add_task(&mut self, text: &str, now: Ms, done: bool) -> Option<String> {
        let text = text.trim();
        if text.is_empty() { return None }
        let order = self.checklist().last().map_or(0, |t| t.order) + 1;
        let id = new_id();
        self.tasks.insert(id.clone(), Task {
            id: id.clone(), text: text.into(), created_at: now, order,
            completed_at: None, session_id: None, archived_at: None,
        });
        self.touch(Store::Tasks, &id);
        if done { self.toggle_task(&id, now) }
        Some(id)
    }
    pub fn toggle_task(&mut self, id: &str, now: Ms) {
        let current = self.state.current_id.clone();
        let Some(t) = self.tasks.get_mut(id).filter(|t| t.archived_at.is_none()) else { return };
        (t.completed_at, t.session_id) = if t.completed_at.is_none() { (Some(now), current) } else { (None, None) };
        self.touch(Store::Tasks, id);
    }
    pub fn reorder(&mut self, ids: &[String]) {
        for (i, id) in ids.iter().enumerate() {
            let order = i as i64 + 1;
            if let Some(t) = self.tasks.get_mut(id).filter(|t| t.order != order) {
                t.order = order;
                self.touch(Store::Tasks, id);
            }
        }
    }
    pub fn edit_text(&mut self, store: Store, id: &str, text: &str) {
        let text = text.trim();
        let target = match store {
            Store::Tasks => self.tasks.get_mut(id).map(|t| &mut t.text),
            Store::Notes => self.notes.get_mut(id).map(|n| &mut n.text),
            _ => None,
        };
        if let Some(t) = target.filter(|t| !text.is_empty() && *t != text) { *t = text.into(); self.touch(store, id); }
    }
    pub fn delete(&mut self, store: Store, id: &str) {
        match store {
            Store::Tasks => { self.tasks.remove(id); }
            Store::Notes => { self.notes.remove(id); }
            _ => return,
        }
        self.touch(store, id);
    }
    /// Undo of a deletion.
    pub fn restore_task(&mut self, mut t: Task, now: Ms) {
        // Its session may have ended, or been merged away, in the meantime.
        if t.session_id.as_ref().is_some_and(|id| !self.sessions.contains_key(id)) { t.session_id = None }
        if t.completed_at.is_some() && t.archived_at.is_none() && t.session_id != self.state.current_id {
            t.archived_at = Some(now);
        }
        let id = t.id.clone();
        self.tasks.insert(id.clone(), t);
        self.touch(Store::Tasks, &id);
    }
    pub fn restore_note(&mut self, n: Note) {
        let id = n.id.clone();
        self.notes.insert(id.clone(), n);
        self.touch(Store::Notes, &id);
    }
    /// Something accomplished in an earlier session, added afterwards.
    pub fn add_past_task(&mut self, session: &str, text: &str, now: Ms) {
        let Some(ended) = self.sessions.get(session).and_then(|s| s.ended_at) else { return };
        let text = text.trim();
        if text.is_empty() { return }
        let id = new_id();
        self.tasks.insert(id.clone(), Task {
            id: id.clone(), text: text.into(), created_at: now, order: 0,
            completed_at: Some(ended), session_id: Some(session.into()), archived_at: Some(now),
        });
        self.touch(Store::Tasks, &id);
    }
    pub fn add_note(&mut self, text: &str, now: Ms, session: Option<&str>) {
        let text = text.trim();
        if text.is_empty() { return }
        let s = session.and_then(|id| self.sessions.get(id)).or(self.current());
        let note = Note {
            id: new_id(), text: text.into(),
            created_at: s.and_then(|s| s.ended_at).unwrap_or(now), session_id: s.map(|s| s.id.clone()),
        };
        self.restore_note(note);
    }
    /// With no session open, finished tasks leave the workspace at midnight.
    pub fn new_day(&mut self, now: Ms) {
        if self.current().is_none() { let today = day_start(now); self.archive(today - 1, today) }
    }

    // --- backup ---
    pub fn export(&self, now: Ms) -> Backup {
        let sessions = self.sessions.values().cloned().map(|mut s| {
            if s.ended_at.is_none() {
                if let Some(last) = s.segments.last_mut() { last.1.get_or_insert(now); }
                s.ended_at = Some(s.last_stop(now));
                s.kind = Kind::Partial;
            }
            s
        }).collect();
        Backup {
            app: "SESSION".into(), version: 1, exported_at: now, sessions,
            tasks: self.tasks.values().cloned().collect(), notes: self.notes.values().cloned().collect(),
        }
    }
    /// Merged by id: importing twice never duplicates, and the live session wins.
    pub fn import(&mut self, data: Backup) -> Result<(), String> {
        let sound = |s: &Session| s.ended_at.is_some() && s.kind != Kind::Active
            && !s.segments.is_empty() && s.segments.iter().all(|g| g.1.is_some());
        if data.app != "SESSION" || !data.sessions.iter().all(sound) {
            return Err("This file is not a SESSION backup.".into());
        }
        for s in data.sessions {
            if Some(&s.id) == self.state.current_id.as_ref() { continue }
            self.touch(Store::Sessions, &s.id.clone());
            self.sessions.insert(s.id.clone(), s);
        }
        for t in data.tasks { self.touch(Store::Tasks, &t.id.clone()); self.tasks.insert(t.id.clone(), t); }
        for n in data.notes { self.restore_note(n) }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    const HOUR: Ms = 60 * MIN;

    fn at(d: u32, h: u32, m: u32) -> Ms { Local.with_ymd_and_hms(2026, 3, d, h, m, 0).unwrap().timestamp_millis() }
    fn t0() -> Ms { at(10, 9, 0) }
    fn cur(e: &Engine) -> &Session { e.current().unwrap() }
    fn ended(e: &Engine) -> Vec<&Session> {
        let mut v: Vec<_> = e.sessions.values().filter(|s| s.ended_at.is_some()).collect();
        v.sort_by_key(|s| s.started_at);
        v
    }
    fn total(e: &Engine, now: Ms) -> Ms { e.sessions.values().map(|s| s.focus(now)).sum() }
    fn texts(e: &Engine) -> Vec<&str> { e.checklist().iter().map(|t| t.text.as_str()).collect() }

    #[test]
    fn rolls_over_at_the_exact_boundary() {
        let (t, mut e) = (t0(), Engine::default());
        e.start(t);
        assert_eq!(e.advance(t + 65 * MIN, false), vec![t + SLOT, t + 2 * SLOT]);
        assert_eq!(cur(&e).number, 3);
        assert_eq!(cur(&e).focus(t + 65 * MIN), 5 * MIN);
        assert_eq!(total(&e, t + 65 * MIN), 65 * MIN);
        assert_eq!(e.state.streak.unwrap().start, t);
    }

    #[test]
    fn paused_time_never_counts() {
        let (t, mut e) = (t0(), Engine::default());
        e.start(t);
        e.pause(t + 10 * MIN);
        assert!(e.advance(t + 5 * HOUR, false).is_empty());
        assert_eq!(cur(&e).focus(t + 5 * HOUR), 10 * MIN);
        e.start(t + 5 * HOUR);
        let end = t + 5 * HOUR + 20 * MIN;
        assert_eq!(e.advance(end, false), vec![end]);
        assert_eq!(ended(&e)[0].focus(end), SLOT);
        assert_eq!(e.sessions.len(), 2);
    }

    #[test]
    fn finished_archive_and_unfinished_carry_over() {
        let (t, mut e) = (t0(), Engine::default());
        e.start(t);
        for (i, x) in ["a", "b", "c"].iter().enumerate() { e.add_task(x, t + i as Ms, false); }
        let b = e.checklist()[1].id.clone();
        let session = cur(&e).id.clone();
        e.toggle_task(&b, t + 5 * MIN);
        assert_eq!(texts(&e), ["a", "b", "c"]);
        e.advance(t + 31 * MIN, false);
        assert_eq!(texts(&e), ["a", "c"]);
        assert_eq!(e.checklist()[1].created_at, t + 2);
        assert_eq!(e.tasks.len(), 3);
        assert_eq!(e.tasks[&b].session_id, Some(session));
    }

    #[test]
    fn ending_early_keeps_a_partial_session() {
        let (t, mut e) = (t0(), Engine::default());
        e.start(t);
        e.pause(t + 12 * MIN);
        e.end(t + 3 * HOUR);
        let s = ended(&e)[0];
        assert_eq!((s.kind, s.ended_at, s.focus(0)), (Kind::Partial, Some(t + 12 * MIN), 12 * MIN));
        assert!(e.current().is_none());
    }

    #[test]
    fn numbering_restarts_with_the_day() {
        let (t, mut e) = (at(10, 23, 50), Engine::default());
        e.start(t);
        e.advance(t + 40 * MIN, false);
        assert_eq!((ended(&e)[0].number, cur(&e).number), (1, 1));
    }

    fn away() -> (Engine, Ms, Ms) {
        let (t, mut e) = (t0(), Engine::default());
        e.start(t);
        e.add_task("before", t + 5 * MIN, true);
        let back = t + 8 * HOUR;
        e.note_absence(t + 10 * MIN, back);
        e.advance(back, false);
        assert_eq!(total(&e, back), 8 * HOUR);
        e.add_task("after", back + MIN, true);
        (e, t, back)
    }
    #[test]
    fn an_absence_can_be_taken_out_while_running() {
        let (mut e, _, back) = away();
        let now = back + 2 * MIN;
        e.discard_gap(now);
        assert_eq!((e.sessions.len(), cur(&e).focus(now)), (1, 12 * MIN));
        assert_eq!(e.state.streak.unwrap().start, back);
        assert_eq!(texts(&e), ["before", "after"]);
        assert!(e.tasks.values().all(|t| t.session_id == e.state.current_id));
    }
    #[test]
    fn an_absence_can_be_taken_out_after_ending() {
        let (mut e, _, back) = away();
        e.end(back + 2 * MIN);
        e.discard_gap(back + 3 * MIN);
        assert!(e.current().is_none() && e.checklist().is_empty());
        assert_eq!((ended(&e).len(), ended(&e)[0].focus(0), ended(&e)[0].kind), (1, 12 * MIN, Kind::Partial));
    }
    #[test]
    fn an_absence_taken_out_late_rolls_over_again() {
        let (mut e, _, back) = away();
        let now = back + 25 * MIN;
        e.discard_gap(now);
        assert_eq!((e.sessions.len(), cur(&e).focus(now)), (2, 5 * MIN));
        assert_eq!((ended(&e)[0].kind, ended(&e)[0].focus(0)), (Kind::Complete, SLOT));
    }
    #[test]
    fn brief_wakes_are_one_absence_and_short_ones_none() {
        let (t, mut e) = (t0(), Engine::default());
        e.start(t);
        e.note_absence(t + MIN, t + 6 * MIN);
        assert!(e.state.gap.is_none());
        e.note_absence(t + 7 * MIN, t + 60 * MIN);
        e.note_absence(t + 61 * MIN, t + 120 * MIN);
        assert_eq!(e.state.gap, Some(Absence { from: t + 7 * MIN, to: t + 120 * MIN }));
        e.keep_gap();
        e.pause(t + 121 * MIN);
        e.note_absence(t + 121 * MIN, t + 200 * MIN);
        assert!(e.state.gap.is_none());
    }

    #[test]
    fn order_past_entries_undo_and_backup() {
        let (t, mut e) = (t0(), Engine::default());
        e.start(t);
        for x in ["a", "b", "c"] { e.add_task(x, t, false); }
        let id = |e: &Engine, i: usize| e.checklist()[i].id.clone();
        let order = [id(&e, 2), id(&e, 0), id(&e, 1)];
        e.reorder(&order);
        assert_eq!(texts(&e), ["c", "a", "b"]);
        let gone = e.tasks[&order[1]].clone();
        e.delete(Store::Tasks, &order[1]);
        e.restore_task(gone, t);
        assert_eq!(texts(&e), ["c", "a", "b"]);
        let now = t + 40 * MIN;
        e.advance(now, false);
        let s = ended(&e)[0].id.clone();
        e.add_past_task(&s, "forgot this", now);
        assert_eq!((e.tasks.len(), e.checklist().len()), (4, 3));
        let mut copy = Engine::default();
        copy.import(e.export(now)).unwrap();
        copy.import(e.export(now)).unwrap();
        assert_eq!((copy.sessions.len(), copy.tasks.len()), (2, 4));
        e.import(e.export(now)).unwrap();
        assert!(e.running());
    }

    #[test]
    fn idle_tasks_leave_at_midnight_and_clocks_can_go_back() {
        let (t, mut e) = (t0(), Engine::default());
        e.add_task("done", t, true);
        e.add_task("open", t, false);
        e.new_day(t + HOUR);
        assert_eq!(e.checklist().len(), 2);
        e.new_day(t + 24 * HOUR);
        assert_eq!(texts(&e), ["open"]);
        e.start(t);
        e.pause(t - HOUR);
        assert_eq!(cur(&e).focus(t - HOUR), 0);
    }
}
