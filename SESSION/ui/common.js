// Shared by the widget and the dashboard: the link to Rust, formatting, and
// the checklist itself.
import { Model, focus, isRunning, SLOT, dayStart } from './model.js';

const { invoke } = window.__TAURI__.core;
const { listen } = window.__TAURI__.event;
export { invoke, listen };
export const $ = (id) => document.getElementById(id);

export let model;
let report = () => {};
export function act(name, fields = {}) {
  return invoke('act', { action: { do: name, ...fields } }).catch((e) => report(String(e)));
}
export async function connect({ render, tick, onError }) {
  report = onError;
  let queue = [], day = dayStart(Date.now());
  const reload = async () => { queue = []; const s = await invoke('snapshot'); model = new Model(s); queue.forEach((c) => model.apply(c)); queue = null; render(); };
  // Listen before asking, so that nothing falls between the two.
  await listen('changes', (e) => { if (queue) queue.push(e.payload); else { model.apply(e.payload); render(); } });
  await listen('settings', (e) => { model.settings = e.payload; render(); });
  await listen('reload', reload);
  await reload();
  setInterval(() => {
    const today = dayStart(Date.now());
    if (today !== day) { day = today; render(); } else tick();
  }, 250);
  document.addEventListener('visibilitychange', () => { if (!document.hidden) render(); });
}

// --- formatting ---
const LOCALE = 'en-GB';
export const pad = (n) => String(n).padStart(2, '0');
export const clock = (ts) => new Date(ts).toLocaleTimeString(LOCALE, { hour: '2-digit', minute: '2-digit' });
export const date = (ts, options) => new Date(ts).toLocaleDateString(LOCALE, options);
export const SHORT = { weekday: 'short', day: 'numeric', month: 'short' };
export const LONG = { weekday: 'long', day: 'numeric', month: 'long', year: 'numeric' };
export function hms(ms) {
  const s = Math.floor(ms / 1000);
  return `${Math.floor(s / 3600)}:${pad(Math.floor(s / 60) % 60)}:${pad(s % 60)}`;
}
export function human(ms) {
  const m = Math.floor(ms / 60000);
  if (m < 1 && ms >= 1000) return `${Math.floor(ms / 1000)}s`;
  return m < 60 ? `${m}m` : `${Math.floor(m / 60)}h ${pad(m % 60)}m`;
}
export const plural = (n, word) => `${n} ${word}${n === 1 ? '' : 's'}`;

/** The state of the countdown at this instant. */
export function countdown(now) {
  const s = model.current;
  const elapsed = s ? Math.min(focus(s, now), SLOT) : 0;
  const left = Math.ceil((SLOT - elapsed) / 1000);
  return { session: s, running: isRunning(s), elapsed, progress: elapsed / SLOT, text: `${pad(Math.floor(left / 60))}:${pad(left % 60)}`, until: now + SLOT - elapsed };
}
export const toggleTimer = () => act(isRunning(model.current) ? 'pause' : 'start');
export function drawGap(box) {
  const { gap } = model.state;
  box.hidden = !gap;
  if (gap) setText(box.firstElementChild, `The timer ran while you were away, ${clock(gap.from)} to ${clock(gap.to)}: ${human(gap.to - gap.from)} counted.`);
}

// --- elements ---
export function el(tag, props = {}, ...children) {
  const node = document.createElement(tag);
  for (const [k, v] of Object.entries(props)) if (k in node) node[k] = v; else node.setAttribute(k, v);
  node.append(...children.flat().filter((c) => c != null));
  return node;
}
export const setText = (node, text) => { if (node.textContent !== text) node.textContent = text; };

/** Text edited in place. Saved while typing; Esc restores. */
function editable(store, record) {
  const node = el('span', { className: 'body', textContent: record.text, spellcheck: false, role: 'textbox', 'aria-label': 'Edit text' });
  node.setAttribute('contenteditable', 'plaintext-only');
  const saved = () => model[store].get(record.id)?.text;
  let original = record.text;
  const write = (text) => act('editText', { store, id: record.id, text });
  node.onfocus = () => { original = saved() ?? original; };
  node.oninput = () => write(node.textContent);
  node.onblur = () => { if (!node.textContent.trim()) node.textContent = saved() ?? original; };
  node.onkeydown = (e) => {
    if (e.key === 'Enter' && !e.shiftKey && !e.isComposing) { e.preventDefault(); node.blur(); }
    if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); node.textContent = original; write(original); node.blur(); }
  };
  return node;
}

/** Rows are reused by id: redrawing never disturbs a caret or a scroll. */
function reconcile(list, records, create, update) {
  const rows = new Map([...list.children].map((row) => [row.dataset.id, row]));
  const wanted = records.map((r) => {
    const row = rows.get(r.id) ?? create(r);
    row.dataset.id = r.id;
    rows.delete(r.id);
    const body = row.querySelector('.body');
    if (body !== document.activeElement) setText(body, r.text);
    update?.(row, r);
    return row;
  });
  rows.forEach((row) => row.remove());
  wanted.forEach((row, i) => { if (list.children[i] !== row) list.insertBefore(row, list.children[i] ?? null); });
}

let undoTimer;
function deleteButton(store, record) {
  return el('button', { className: 'del', type: 'button', 'aria-label': 'Delete', title: 'Delete', onclick: () => {
    const copy = model[store].get(record.id);
    act('delete', { store, id: record.id });
    toast('Deleted.', () => act(store === 'tasks' ? 'restoreTask' : 'restoreNote', { record: copy }));
  } }, '×');
}
export function toast(message, undo) {
  const box = $('toast'), dialog = document.querySelector('dialog[open]');
  (dialog ?? document.body).append(box); // a modal dialog covers everything outside it
  box.firstElementChild.textContent = message;
  box.lastElementChild.hidden = !undo;
  box.lastElementChild.onclick = () => { box.hidden = true; undo(); };
  box.hidden = false;
  clearTimeout(undoTimer);
  undoTimer = setTimeout(() => { box.hidden = true; }, 7000);
}

// --- checklist ---
let dragging = false;
function reorder(ids) {
  return act('reorder', { ids: [...ids, ...model.finished().map((t) => t.id)] });
}
export function drawChecklist(openList, doneList, carried) {
  if (dragging) return;
  const row = (t) => {
    const body = editable('tasks', t);
    body.addEventListener('keydown', async (e) => {
      if (!e.altKey || !['ArrowUp', 'ArrowDown'].includes(e.key)) return;
      e.preventDefault();
      const ids = model.open().map((x) => x.id), i = ids.indexOf(t.id), j = i + (e.key === 'ArrowUp' ? -1 : 1);
      if (i < 0 || j < 0 || j >= ids.length) return;
      [ids[i], ids[j]] = [ids[j], ids[i]];
      await reorder(ids);
      requestAnimationFrame(() => body.focus());
    });
    const li = el('li', { className: 'task' },
      el('span', { className: 'grip', title: 'Drag to reorder', onpointerdown: (e) => startDrag(e, li) }),
      el('button', { className: 'check', type: 'button', role: 'checkbox', onclick: () => act('toggleTask', { id: t.id }) }),
      body, el('span', { className: 'since' }), deleteButton('tasks', t));
    return li;
  };
  const update = (li, t) => {
    const check = li.querySelector('.check');
    check.setAttribute('aria-checked', !!t.completedAt);
    check.setAttribute('aria-label', t.text);
    const since = li.querySelector('.since'), n = carried && !t.completedAt ? model.carried(t) : 0;
    setText(since, t.completedAt ? clock(t.completedAt) : n
      ? `since ${dayStart(t.createdAt) === dayStart(Date.now()) ? clock(t.createdAt) : date(t.createdAt, { day: 'numeric', month: 'short' })}` : '');
    since.title = n ? `Carried forward through ${plural(n, 'session')}` : '';
  };
  reconcile(openList, model.open(), row, update);
  reconcile(doneList, model.finished(), row, update);
}
export function drawPastTasks(list, tasks) {
  reconcile(list, tasks, (t) => el('li', { className: 'task' }, el('time', {}, clock(t.completedAt)), editable('tasks', t), deleteButton('tasks', t)));
}
export function drawNotes(list, notes) {
  reconcile(list, notes, (n) => el('li', { className: 'note' }, el('time', {}, clock(n.createdAt)), editable('notes', n), deleteButton('notes', n)));
}

function startDrag(e, row) {
  if (e.button !== 0) return;
  e.preventDefault();
  document.activeElement?.blur();
  const list = row.parentElement, scroller = list.closest('.scroll') ?? list;
  dragging = true;
  row.classList.add('dragging');
  document.body.classList.add('is-dragging');
  const move = (ev) => {
    const box = scroller.getBoundingClientRect();
    if (ev.clientY < box.top + 20) scroller.scrollTop -= 8;
    if (ev.clientY > box.bottom - 20) scroller.scrollTop += 8;
    const before = [...list.children].find((r) => {
      if (r === row) return false;
      const b = r.getBoundingClientRect();
      return ev.clientY < b.top + b.height / 2;
    }) ?? null;
    if (row.nextSibling !== before) list.insertBefore(row, before);
  };
  const stop = async () => {
    removeEventListener('pointermove', move);
    removeEventListener('pointerup', stop);
    removeEventListener('pointercancel', stop);
    row.classList.remove('dragging');
    document.body.classList.remove('is-dragging');
    await reorder([...list.children].map((r) => r.dataset.id));
    dragging = false;
  };
  addEventListener('pointermove', move);
  addEventListener('pointerup', stop);
  addEventListener('pointercancel', stop);
}

/** Enter adds; Shift+Enter adds something already done. */
export function wireEntry(scroller) {
  const input = $('task-input');
  const add = async (done) => {
    const text = input.value;
    if (!text.trim()) return;
    input.value = '';
    await act('addTask', { text, done });
    requestAnimationFrame(() => { scroller.scrollTop = scroller.scrollHeight; });
  };
  $('task-form').onsubmit = (e) => { e.preventDefault(); add(false); };
  input.onkeydown = (e) => {
    if (e.key === 'Enter' && e.shiftKey && !e.isComposing) { e.preventDefault(); add(true); }
  };
  if ($('task-done')) $('task-done').onclick = () => { add(true); input.focus(); };
}
export function wireSpace() {
  addEventListener('keydown', (e) => {
    if (e.code !== 'Space' || e.repeat || e.metaKey || e.ctrlKey || e.altKey || document.querySelector('dialog[open]')) return;
    if (e.target.closest('button, input, textarea, select, summary, [contenteditable]')) return;
    e.preventDefault();
    toggleTimer();
  });
}
