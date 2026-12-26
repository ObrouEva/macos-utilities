import { $, LONG, SHORT, act, clock, connect, countdown, date, drawChecklist, drawGap, drawNotes, drawPastTasks, el, hms, human, invoke, listen, model, plural, setText, toast, toggleTimer, wireEntry, wireSpace } from './common.js';
import { SLOT, addDays, dayStart, daysBetween, focus, monthStart, weekStart } from './model.js';

let view = 'dashboard', openRecord = null, minute = 0;
const chart = { mode: 'week', at: Date.now() };
const archive = { mode: 'week', at: Date.now(), from: null, to: null };

// --- live values ---
function tick() {
  // Totals are shown to the minute; everything else changes by event.
  if (minute !== Math.floor(Date.now() / 60000)) return render();
  const now = Date.now(), c = countdown(now), s = c.session;
  setText($('status'), !s ? 'No session' : `Session ${s.number} ${c.running ? 'running' : 'paused'}  ${view === 'archive' ? c.text : ''}`.trim());
  if (view !== 'dashboard') return;
  setText($('countdown'), c.text);
  $('arc').style.strokeDashoffset = c.progress;
  setText($('dial-sub'), !s ? '' : c.running ? `until ${clock(c.until)}` : 'Paused');
  setText($('stat-focus'), hms(model.day(now, now).focus));
  setText($('stat-streak'), hms(model.streak(now)));
  const fill = document.querySelector('#timeline .active .fill');
  if (fill) fill.style.width = `${c.progress * 100}%`;
}

function render() {
  const now = Date.now(), c = countdown(now);
  minute = Math.floor(now / 60000);
  document.body.classList.toggle('paused', !!c.session && !c.running);
  setText($('date'), date(now, LONG));
  $('dashboard').hidden = view !== 'dashboard';
  $('archive').hidden = view !== 'archive';
  $('go-archive').setAttribute('aria-current', view === 'archive' ? 'page' : 'false');
  drawGap($('gap'));
  if (view === 'dashboard') drawDashboard(now, c); else drawArchive(now);
  if (openRecord) drawRecord();
  drawSettings();
  tick();
}

function drawDashboard(now, { session: s, running }) {
  const today = model.day(now, now);
  setText($('stat-sessions'), String(today.completed));
  setText($('stat-done'), String(today.done.length));
  setText($('dial-session'), s ? `Session ${s.number}` : '');
  setText($('toggle'), !s ? 'Start' : running ? 'Pause' : 'Resume');
  $('end').hidden = !s;
  setText($('continuous'), running ? 'Continuous: the next session follows on its own' : '');
  const intention = s ? s.intention : model.state.intention;
  if (document.activeElement !== $('intention') && $('intention').value !== intention) $('intention').value = intention;
  drawTimeline($('timeline'), today, now, 'Today’s sessions will line up here.');
  drawChecklist($('open'), $('done'), true);
  $('finished').hidden = !model.finished().length;
  drawNotes($('notes'), s ? model.of(s.id).notes : today.notes.filter((n) => !n.sessionId));
  drawChart(now);
  drawRecent();
}

// --- timeline ---
function drawTimeline(box, data, now, empty) {
  const blocks = data.sessions.map((s) => ({ s, count: model.of(s.id).done.length }));
  const signature = JSON.stringify(blocks.map(({ s, count }) => [s.id, s.kind, s.endedAt, count]));
  if (box.dataset.signature === signature) return;
  const grew = box.childElementCount !== blocks.length;
  box.dataset.signature = signature;
  box.replaceChildren(...blocks.map(({ s, count }) => {
    const live = s.endedAt === null, length = Math.min(focus(s, now), SLOT), fill = el('span', { className: 'fill' });
    fill.style.width = `${(length / SLOT) * 100}%`;
    const block = el(live ? 'div' : 'button', { className: `slot ${s.kind}` },
      el('span', { className: `box${count ? '' : ' none'}` }, `${count} done`, fill),
      el('span', { className: 'caption' }, el('time', {}, String(s.number)), el('time', {}, clock(s.startedAt))));
    if (!live) {
      block.title = `${clock(s.startedAt)} to ${clock(s.endedAt)}, ${human(length)} of focus`;
      block.setAttribute('aria-label', `Session ${s.number}, ${block.title}, ${count} done`);
      block.onclick = () => showRecord(s.id);
    }
    return block;
  }));
  if (!blocks.length) box.append(el('p', { className: 'quiet' }, empty));
  if (grew) box.scrollLeft = box.scrollWidth;
}

// --- weekly and monthly focus ---
function period(mode, at) {
  if (mode === 'day') return [dayStart(at), addDays(at, 1)];
  if (mode === 'week') return [weekStart(at), addDays(weekStart(at), 7)];
  return [monthStart(at), monthStart(at, 1)];
}
function step(mode, at, n) {
  return mode === 'month' ? monthStart(at, n) : addDays(at, n * (mode === 'week' ? 7 : 1));
}
function periodName(mode, from, to) {
  if (mode === 'day') return date(from, LONG);
  if (mode === 'month') return date(from, { month: 'long', year: 'numeric' });
  return `${date(from, { day: 'numeric', month: 'short' })} to ${date(addDays(to, -1), { day: 'numeric', month: 'short', year: 'numeric' })}`;
}
const totals = (d) => [d.focus < 60000 ? '0m' : human(d.focus), plural(d.completed, 'session'), `${d.done.length} done`].join(' · ');

function drawChart(now) {
  const [from, to] = period(chart.mode, chart.at), HOUR = 3600000;
  setText($('chart-title'), periodName(chart.mode, from, to));
  $('chart-tabs').querySelectorAll('button').forEach((b) => b.setAttribute('aria-pressed', b.dataset.mode === chart.mode));
  setText($('chart-sum'), totals(model.span(from, to, now)));
  $('chart-next').disabled = to > now;
  $('chart-next').style.opacity = to > now ? .3 : '';
  const days = daysBetween(from, to).map((ts) => ({ ts, d: model.day(ts, now) }));
  const signature = JSON.stringify([from, chart.mode, dayStart(now), days.map(({ d }) => [Math.floor(d.focus / 60000), d.completed, d.done.length])]);
  if ($('chart').dataset.signature === signature) return;
  $('chart').dataset.signature = signature;

  const most = Math.max(HOUR, ...days.map(({ d }) => d.focus)) / HOUR;
  const unit = [0.5, 1, 2, 3, 4, 6, 8].find((u) => most / u <= 3) ?? 8, top = Math.ceil(most / unit) * unit;
  const grid = [];
  for (let h = unit; h <= top; h += unit) {
    const line = el('div', { className: 'grid' }, el('span', {}, h < 1 ? '30m' : `${h}h`));
    line.style.bottom = `${(h / top) * 100}%`;
    grid.push(line);
  }
  const bars = days.map(({ ts, d }) => {
    const bar = el('button', { className: `bar${ts === dayStart(now) ? ' today' : ''}` }), day = new Date(ts).getDate();
    if (d.focus > 0) {
      const mark = el('i');
      mark.style.height = `max(2px, ${(d.focus / HOUR / top) * 100}%)`;
      bar.append(mark);
    }
    if (chart.mode === 'week') bar.append(el('b', {}, date(ts, { weekday: 'short' })));
    else if (day === 1 || day % 5 === 0) bar.append(el('b', {}, String(day)));
    bar.setAttribute('aria-label', `${date(ts, LONG)}, ${totals(d)}`);
    bar.onclick = () => openArchive('day', ts);
    bar.onmouseenter = bar.onfocus = () => showTip(bar, `${date(ts, SHORT)}\n${totals(d)}`);
    bar.onmouseleave = bar.onblur = () => { $('tip').hidden = true; };
    return bar;
  });
  $('tip').hidden = true;
  $('chart').replaceChildren(el('div', { className: 'plot' }, grid, el('div', { className: 'bars' }, bars)));
}
function showTip(target, text) {
  const tip = $('tip'), b = (target.querySelector('i') ?? target).getBoundingClientRect();
  tip.textContent = text;
  tip.hidden = false;
  const half = tip.offsetWidth / 2 + 8;
  tip.style.left = `${Math.min(innerWidth - half, Math.max(half, b.left + b.width / 2))}px`;
  tip.style.top = `${target.querySelector('i') ? b.top : b.bottom}px`;
}

// --- session details ---
const lines = (title, items, stamp, q) => (items.length ? [el('h4', {}, title), ...items.map((x) =>
  el('div', { className: 'lines' }, stamp ? el('time', {}, clock(x[stamp])) : null, el('span', {}, highlight(x.text, q))))] : []);
function highlight(text, q) {
  if (!q) return [text];
  const out = [], low = text.toLowerCase();
  let i = 0;
  // Case folding can change the length of a few letters; then show it plain.
  if (low.length !== text.length) return [text];
  for (let j; (j = low.indexOf(q, i)) >= 0; i = j + q.length) out.push(text.slice(i, j), el('mark', {}, text.slice(j, j + q.length)));
  return [...out, text.slice(i)];
}

function drawRecent() {
  const list = model.recent(8);
  const signature = JSON.stringify(list.map((s) => [s.id, s.endedAt, s.intention, model.of(s.id)]));
  if ($('recent').dataset.signature === signature) return;
  $('recent').dataset.signature = signature;
  const open = new Set([...$('recent').querySelectorAll('[open]')].map((d) => d.dataset.id));
  $('recent').replaceChildren(...list.map((s) => {
    const { done, notes } = model.of(s.id);
    const row = el('details', {},
      el('summary', {}, el('span', {}, `Session ${s.number}`), el('span', { className: 'quiet' }, date(s.startedAt, SHORT)),
        el('span', { className: 'num' }, `${clock(s.startedAt)} to ${clock(s.endedAt)}`),
        el('span', { className: 'num' }, human(focus(s, s.endedAt))),
        el('span', { className: 'quiet' }, [`${done.length} done`, s.kind === 'partial' ? 'partial' : null, s.intention || null].filter(Boolean).join(' · '))),
      el('div', { className: 'detail' }, ...lines('Accomplishments', done, 'completedAt'), ...lines('Insights', notes, 'createdAt'),
        el('h4', {}, el('button', { onclick: () => showRecord(s.id) }, 'Edit or add'))));
    row.dataset.id = s.id;
    row.open = open.has(s.id);
    return row;
  }));
  if (!list.length) $('recent').append(el('p', { className: 'quiet' }, 'Finished sessions will be kept here.'));
}

function showRecord(id) {
  openRecord = id;
  const s = model.sessions.get(id);
  const entry = (placeholder, name) => {
    const input = el('input', { placeholder, 'aria-label': placeholder, autocomplete: 'off' });
    return el('form', { className: 'entry', onsubmit: (e) => { e.preventDefault(); act(name, { session: id, text: input.value }); input.value = ''; } }, input);
  };
  $('record').replaceChildren(
    el('div', { className: 'head' }, el('h3', { id: 'record-title' }, `Session ${s.number}`), el('button', { onclick: () => $('record').close() }, 'Close')),
    el('p', { className: 'quiet' }, [date(s.startedAt, SHORT), `${clock(s.startedAt)} to ${clock(s.endedAt)}`, `${human(focus(s, s.endedAt))} of focus`, s.kind === 'partial' ? 'partial' : null].filter(Boolean).join(' · ')),
    ...(s.intention ? [el('h4', {}, 'Intention'), el('p', {}, s.intention)] : []),
    el('h4', {}, 'Accomplishments'), el('ul', { className: 'past-tasks' }), entry('Add something you accomplished', 'addPastTask'),
    el('h4', {}, 'Insights'), el('ul', { className: 'past-notes' }), entry('Add an insight', 'addNote'));
  drawRecord();
  $('record').showModal();
}
function drawRecord() {
  const s = model.sessions.get(openRecord);
  if (!s || s.endedAt === null) return $('record').close();
  const { done, notes } = model.of(openRecord);
  drawPastTasks($('record').querySelector('.past-tasks'), done);
  drawNotes($('record').querySelector('.past-notes'), notes);
}

// --- archive ---
function openArchive(mode, at) {
  view = 'archive';
  if (mode) Object.assign(archive, { mode, at });
  $('search').value = '';
  render();
  scrollTo(0, 0);
}
function openDashboard() { view = 'dashboard'; render(); scrollTo(0, 0); }

const inputDate = (ts) => { const d = new Date(ts); return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`; };
const readDate = (v) => { const [y, m, d] = v.split('-').map(Number); return y > 1970 ? new Date(y, m - 1, d).getTime() : null; };

function drawArchive(now) {
  const q = $('search').value.trim().toLowerCase(), { mode } = archive;
  const first = model.earliest(now), end = addDays(now, 1);
  let from, to;
  if (q) [from, to] = [first, end];
  else if (mode === 'range') {
    archive.from ??= addDays(now, -29);
    archive.to ??= dayStart(now);
    from = Math.min(archive.from, archive.to);
    to = addDays(Math.max(archive.from, archive.to), 1);
    for (const k of ['from', 'to']) if (document.activeElement !== $(k)) $(k).value = inputDate(archive[k]);
  } else [from, to] = period(mode, archive.at);

  $('period-tabs').querySelectorAll('button').forEach((b) => b.setAttribute('aria-pressed', !q && b.dataset.mode === mode));
  $('stepper').hidden = !!q || mode === 'range';
  $('range').hidden = !!q || mode !== 'range';
  $('next').style.visibility = to > now ? 'hidden' : '';
  $('now').style.visibility = from <= now && to > now ? 'hidden' : '';

  const match = (x) => !q || x.text.toLowerCase().includes(q);
  const all = model.span(from, to, now);
  const [done, notes] = [all.done.filter(match), all.notes.filter(match)];
  setText($('period'), q ? `${plural(done.length + notes.length, 'result')} for “${$('search').value.trim()}”` : periodName(mode, from, to));
  $('archive-stats').hidden = !!q;
  const stat = (value, label) => el('div', {}, el('span', { className: 'num' }, value), el('span', { className: 'label' }, label));
  $('archive-stats').replaceChildren(stat(human(all.focus), 'Focus'), stat(String(all.completed), 'Sessions completed'),
    stat(String(all.done.length), 'Tasks completed'), stat(String(all.notes.length), 'Insights'));

  const signature = JSON.stringify([from, to, q, mode, all.sessions.map((s) => [s.id, s.kind, s.endedAt]), done, notes, model.open()]);
  if ($('results').dataset.signature === signature) return;
  $('results').dataset.signature = signature;
  const days = daysBetween(Math.max(from, first), Math.min(to, end)).reverse().map((ts) => {
    const d = model.day(ts, now), dDone = d.done.filter(match), dNotes = d.notes.filter(match);
    if (q ? !dDone.length && !dNotes.length : !d.sessions.length && !dDone.length && !dNotes.length && mode !== 'day') return null;
    const strip = el('div', { className: 'timeline' });
    if (!q) drawTimeline(strip, d, now, 'No sessions.');
    const last = addDays(ts, 1);
    return el('section', { className: 'day-block' },
      el('div', {}, el('button', { className: 'day-name', onclick: () => openArchive('day', ts) }, date(ts, { weekday: 'long', day: 'numeric', month: 'long' })),
        el('p', { className: 'quiet' }, totals(d))),
      el('div', {}, q ? null : strip, ...lines('Accomplishments', dDone, 'completedAt', q), ...lines('Insights and discoveries', dNotes, 'createdAt', q),
        ...(mode === 'day' && !q ? lines(last > now ? 'Still open' : 'Still open at the end of the day', model.unfinishedAt(last)) : [])));
  }).filter(Boolean);
  $('results').replaceChildren(...(days.length ? days : [el('p', { className: 'quiet' }, q ? 'Nothing matches.' : 'Nothing was recorded in this period.')]));
}

// --- settings ---
let recording = false;
function drawSettings() {
  const s = model.settings;
  $('set-sound').checked = s.sound;
  $('set-keep').checked = s.keepWidget;
  $('set-monitor').value = s.dashboardOn;
  setText($('set-shortcut'), recording ? 'Press keys' : s.shortcutLabel);
}
const change = (patch) => invoke('set_settings', { settings: { ...model.settings, ...patch } }).catch((e) => { toast(String(e)); drawSettings(); });
function recordShortcut(e) {
  if (!recording) return;
  e.preventDefault();
  e.stopPropagation();
  if (['Control', 'Alt', 'Shift', 'Meta'].includes(e.key)) return;
  recording = false;
  const modifiers = [['ctrlKey', 'Control', '⌃'], ['altKey', 'Alt', '⌥'], ['shiftKey', 'Shift', '⇧'], ['metaKey', 'Super', '⌘']].filter(([k]) => e[k]);
  if (e.key === 'Escape' || !modifiers.some(([k]) => k !== 'shiftKey')) return drawSettings();
  // keyCode follows the keyboard layout, so AZERTY shows the letter printed on the key.
  const key = e.keyCode >= 48 && e.keyCode <= 90 ? String.fromCharCode(e.keyCode) : e.code.replace(/^(Key|Digit|Arrow)/, '');
  change({ shortcut: [...modifiers.map((m) => m[1]), e.code].join('+'), shortcutLabel: modifiers.map((m) => m[2]).join('') + key });
}

// --- wiring ---
$('ticks').innerHTML = Array.from({ length: 60 }, (_, i) => `<line${i % 5 ? '' : ' class="major"'} x1="200" x2="200" y1="4" y2="${i % 5 ? 9 : 13}" transform="rotate(${i * 6} 200 200)"/>`).join('');
$('toggle').onclick = toggleTimer;
$('end').onclick = () => act('end');
$('intention').oninput = (e) => act('setIntention', { text: e.target.value });
$('intention').onkeydown = (e) => { if (['Enter', 'Escape'].includes(e.key)) e.target.blur(); };
$('gap-keep').onclick = () => act('keepGap');
$('gap-discard').onclick = () => act('discardGap');
wireEntry($('scroll'));
wireSpace();
const note = $('note-input'), fit = () => { note.style.height = 'auto'; note.style.height = `${note.scrollHeight}px`; };
note.oninput = fit;
note.onkeydown = (e) => {
  if (e.key !== 'Enter' || e.shiftKey || e.isComposing) return;
  e.preventDefault();
  act('addNote', { text: note.value });
  note.value = '';
  fit();
};
$('go-widget').onclick = () => invoke('show', { view: 'widget' });
$('go-archive').onclick = () => (view === 'archive' ? openDashboard() : openArchive());
$('all-sessions').onclick = () => openArchive();
$('back').onclick = openDashboard;
$('chart-tabs').onclick = (e) => { if (e.target.dataset.mode) { chart.mode = e.target.dataset.mode; render(); } };
$('chart-prev').onclick = () => { chart.at = step(chart.mode, chart.at, -1); render(); };
$('chart-next').onclick = () => { chart.at = step(chart.mode, chart.at, 1); render(); };
$('period-tabs').onclick = (e) => { if (e.target.dataset.mode) { archive.mode = e.target.dataset.mode; $('search').value = ''; render(); } };
$('prev').onclick = () => { archive.at = step(archive.mode, archive.at, -1); render(); };
$('next').onclick = () => { archive.at = step(archive.mode, archive.at, 1); render(); };
$('now').onclick = () => { archive.at = Date.now(); render(); };
for (const k of ['from', 'to']) $(k).onchange = (e) => { const t = readDate(e.target.value); if (t) { archive[k] = t; render(); } };
$('search').oninput = () => render();
$('record').onclose = () => { openRecord = null; document.body.append($('toast')); };
for (const d of [$('record'), $('settings')]) d.addEventListener('mousedown', (e) => {
  const b = d.getBoundingClientRect();
  if (e.target === d && (e.clientX < b.left || e.clientX > b.right || e.clientY < b.top || e.clientY > b.bottom)) d.close();
});
$('go-settings').onclick = () => $('settings').showModal();
$('settings-close').onclick = () => $('settings').close();
$('settings').onclose = () => { recording = false; document.body.append($('toast')); };
$('set-sound').onchange = (e) => change({ sound: e.target.checked });
$('set-keep').onchange = (e) => change({ keepWidget: e.target.checked });
$('set-monitor').onchange = (e) => change({ dashboardOn: e.target.value });
$('set-shortcut').onclick = () => { recording = true; drawSettings(); };
addEventListener('keydown', recordShortcut, true);
$('export').onclick = () => invoke('export_backup', { name: `session-backup-${inputDate(Date.now())}.json` }).then((ok) => ok && toast('Backup saved.'), (e) => toast(String(e)));
$('import').onclick = () => invoke('import_backup').then((ok) => ok && toast('Backup imported.'), (e) => toast(String(e)));
addEventListener('keydown', (e) => {
  if (!e.metaKey || document.querySelector('dialog[open]')) return;
  if (e.key === ',') { e.preventDefault(); $('settings').showModal(); }
  if (e.key === 'f') { e.preventDefault(); if (view !== 'archive') openArchive(); $('search').focus(); }
});
addEventListener('contextmenu', (e) => { if (!e.target.closest('input, textarea, [contenteditable]')) e.preventDefault(); });
listen('view', (e) => { if (e.payload === 'archive') openArchive(); });
connect({ render, tick, onError: (e) => toast(e) });
