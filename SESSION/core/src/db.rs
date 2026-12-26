//! SQLite storage. Each record is one row, and each action is one transaction:
//! it lands entirely or not at all.

use crate::engine::{Engine, Store};
use rusqlite::{Connection, OptionalExtension, Result, params};
use serde::de::DeserializeOwned;
use std::path::Path;

pub struct Db(Connection);

fn table(store: Store) -> &'static str {
    match store { Store::Sessions => "sessions", Store::Tasks => "tasks", Store::Notes => "notes", Store::State => "state" }
}

impl Db {
    pub fn open(path: &Path) -> Result<Db> {
        let c = Connection::open(path)?;
        c.pragma_update(None, "journal_mode", "WAL")?;
        for t in ["sessions", "tasks", "notes", "state", "meta"] {
            c.execute(&format!("CREATE TABLE IF NOT EXISTS {t} (id TEXT PRIMARY KEY, data TEXT NOT NULL)"), [])?;
        }
        Ok(Db(c))
    }

    fn all<T: DeserializeOwned>(&self, store: Store) -> Result<Vec<T>> {
        let mut q = self.0.prepare(&format!("SELECT data FROM {}", table(store)))?;
        q.query_map([], |r| r.get::<_, String>(0))?
            .map(|r| serde_json::from_str(&r?).map_err(|e| rusqlite::Error::FromSqlConversionFailure(0, rusqlite::types::Type::Text, e.into())))
            .collect()
    }
    pub fn load(&self) -> Result<Engine> {
        Ok(Engine::new(
            self.all(Store::Sessions)?, self.all(Store::Tasks)?, self.all(Store::Notes)?,
            self.all(Store::State)?.pop().unwrap_or_default(),
        ))
    }

    pub fn save(&mut self, engine: &Engine, dirty: &[(Store, String)]) -> Result<()> {
        let tx = self.0.transaction()?;
        for (store, id) in dirty {
            let t = table(*store);
            match engine.record(*store, id) {
                Some(r) => tx.execute(&format!("INSERT OR REPLACE INTO {t} VALUES (?1, ?2)"), params![id, r.to_string()])?,
                None => tx.execute(&format!("DELETE FROM {t} WHERE id = ?1"), [id])?,
            };
        }
        tx.commit()
    }

    pub fn meta<T: DeserializeOwned>(&self, key: &str) -> Option<T> {
        let s: String = self.0.query_row("SELECT data FROM meta WHERE id = ?1", [key], |r| r.get(0)).optional().ok()??;
        serde_json::from_str(&s).ok()
    }
    pub fn set_meta(&self, key: &str, value: &impl serde::Serialize) -> Result<()> {
        let json = serde_json::to_string(value).unwrap_or_default();
        self.0.execute("INSERT OR REPLACE INTO meta VALUES (?1, ?2)", params![key, json]).map(drop)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn survives_reopening() {
        let path = std::env::temp_dir().join(format!("session-test-{}.db", std::process::id()));
        let mut db = Db::open(&path).unwrap();
        let mut e = db.load().unwrap();
        e.start(1_000);
        e.add_task("x", 1_000, false);
        let gone = e.add_task("y", 1_000, false).unwrap();
        let d = e.take_dirty();
        db.save(&e, &d).unwrap();
        e.delete(Store::Tasks, &gone);
        let d = e.take_dirty();
        db.save(&e, &d).unwrap();
        db.set_meta("lastSeen", &42i64).unwrap();
        drop(db);
        let db = Db::open(&path).unwrap();
        let back = db.load().unwrap();
        assert_eq!((&back.sessions, &back.tasks, &back.state), (&e.sessions, &e.tasks, &e.state));
        assert_eq!(db.meta::<i64>("lastSeen"), Some(42));
        for ext in ["db", "db-wal", "db-shm"] { let _ = std::fs::remove_file(path.with_extension(ext)); }
    }
}
