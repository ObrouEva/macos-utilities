// A read-only mirror of the record. Rust owns the data and sends changes;
// everything here only derives what is shown from it.

export const SLOT = 30 * 60 * 1000;

export function dayStart(ts) {
  const d = new Date(ts);
  return new Date(d.getFullYear(), d.getMonth(), d.getDate()).getTime();
}
export function addDays(ts, n) {
  const d = new Date(ts);
  return new Date(d.getFullYear(), d.getMonth(), d.getDate() + n).getTime();
}
/** Weeks start on Monday. */
export const weekStart = (ts) => addDays(ts, -((new Date(ts).getDay() + 6) % 7));
export function monthStart(ts, n = 0) {
  const d = new Date(ts);
  return new Date(d.getFullYear(), d.getMonth() + n, 1).getTime();
}
export function daysBetween(from, to) {
  const days = [];
  for (let d = dayStart(from); d < to; d = addDays(d, 1)) days.push(d);
  return days;
}

export function focusBetween(session, from, to, now) {
  let total = 0;
  for (const [a, b] of session.segments) total += Math.max(0, Math.min(b ?? now, to) - Math.max(a, from));
  return total;
}
export const focus = (session, now) => focusBetween(session, -Infinity, Infinity, now);
export const isRunning = (session) => !!session && session.segments.at(-1)[1] === null;

const byOrder = (a, b) => a.order - b.order || a.createdAt - b.createdAt;
const byDone = (a, b) => a.completedAt - b.completedAt || a.createdAt - b.createdAt;
const byCreated = (a, b) => a.createdAt - b.createdAt;

export class Model {
  constructor(snapshot) {
    const index = (list) => new Map(list.map((x) => [x.id, x]));
    this.sessions = index(snapshot.sessions);
    this.tasks = index(snapshot.tasks);
    this.notes = index(snapshot.notes);
    this.state = snapshot.state;
    this.settings = snapshot.settings;
  }
  apply(changes) {
    for (const { store, id, record } of changes) {
      if (store === 'state') this.state = record;
      else if (record) this[store].set(id, record);
      else this[store].delete(id);
    }
  }

  get current() { return this.sessions.get(this.state.currentId) ?? null; }
  /** The checklist: unfinished, and finished in this session. */
  open() { return [...this.tasks.values()].filter((t) => !t.archivedAt && !t.completedAt).sort(byOrder); }
  finished() { return [...this.tasks.values()].filter((t) => !t.archivedAt && t.completedAt).sort(byDone); }
  /** How many sessions have ended since a task was written. */
  carried(task) {
    let n = 0;
    for (const s of this.sessions.values()) if (s.endedAt > task.createdAt) n++;
    return n;
  }
  streak(now) {
    const { streak } = this.state;
    return streak ? Math.max(0, (streak.end ?? now) - streak.start) : 0;
  }

  of(sessionId) {
    const mine = (x) => x.sessionId === sessionId;
    return { done: [...this.tasks.values()].filter(mine).sort(byDone), notes: [...this.notes.values()].filter(mine).sort(byCreated) };
  }
  recent(count) {
    return [...this.sessions.values()].filter((s) => s.endedAt !== null).sort((a, b) => b.startedAt - a.startedAt).slice(0, count);
  }

  /** Everything recorded in [from, to). A session across midnight splits its
   *  time between the days and counts as completed where it ended. */
  span(from, to, now) {
    const within = (t) => t !== null && t >= from && t < to;
    const sessions = [...this.sessions.values()]
      .filter((s) => focusBetween(s, from, to, now) > 0 || within(s.endedAt ?? s.startedAt) || (s.endedAt === null && within(now)))
      .sort((a, b) => a.startedAt - b.startedAt);
    return {
      from, to, sessions,
      focus: sessions.reduce((sum, s) => sum + focusBetween(s, from, to, now), 0),
      completed: sessions.filter((s) => s.kind === 'complete' && within(s.endedAt)).length,
      done: [...this.tasks.values()].filter((t) => within(t.completedAt)).sort(byDone),
      notes: [...this.notes.values()].filter((n) => within(n.createdAt)).sort(byCreated),
    };
  }
  day(ts, now) { return this.span(dayStart(ts), addDays(ts, 1), now); }
  /** What was still open when a day ended. */
  unfinishedAt(end) {
    return [...this.tasks.values()].filter((t) => t.createdAt < end && (!t.completedAt || t.completedAt >= end)).sort(byOrder);
  }
  /** The very first trace, so that browsing knows where to stop. */
  earliest(now) {
    let t = now;
    for (const s of this.sessions.values()) t = Math.min(t, s.startedAt);
    for (const x of this.tasks.values()) t = Math.min(t, x.completedAt ?? x.createdAt);
    for (const n of this.notes.values()) t = Math.min(t, n.createdAt);
    return dayStart(t);
  }
}
