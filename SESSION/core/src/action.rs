//! What a window can ask for.

use crate::engine::{Engine, Ms, Note, Store, Task};
use serde::Deserialize;

#[derive(Deserialize)]
#[serde(tag = "do", rename_all = "camelCase", rename_all_fields = "camelCase")]
pub enum Action {
    Start, Pause, End, KeepGap, DiscardGap,
    SetIntention { text: String },
    AddTask { text: String, #[serde(default)] done: bool },
    ToggleTask { id: String },
    Reorder { ids: Vec<String> },
    AddPastTask { session: String, text: String },
    AddNote { text: String, session: Option<String> },
    EditText { store: Store, id: String, text: String },
    Delete { store: Store, id: String },
    RestoreTask { record: Task },
    RestoreNote { record: Note },
}

impl Engine {
    pub fn act(&mut self, action: Action, now: Ms) {
        match action {
            Action::Start => self.start(now),
            Action::Pause => self.pause(now),
            Action::End => self.end(now),
            Action::KeepGap => self.keep_gap(),
            Action::DiscardGap => self.discard_gap(now),
            Action::SetIntention { text } => self.set_intention(text),
            Action::AddTask { text, done } => { self.add_task(&text, now, done); }
            Action::ToggleTask { id } => self.toggle_task(&id, now),
            Action::Reorder { ids } => self.reorder(&ids),
            Action::AddPastTask { session, text } => self.add_past_task(&session, &text, now),
            Action::AddNote { text, session } => self.add_note(&text, now, session.as_deref()),
            Action::EditText { store, id, text } => self.edit_text(store, &id, &text),
            Action::Delete { store, id } => self.delete(store, &id),
            Action::RestoreTask { record } => self.restore_task(record, now),
            Action::RestoreNote { record } => self.restore_note(record),
        }
    }
}
