import { $, act, connect, countdown, drawChecklist, drawGap, el, hms, invoke, model, setText, toast, toggleTimer, wireEntry, wireSpace } from './common.js';

function tick() {
  const now = Date.now(), c = countdown(now);
  setText($('countdown'), c.text);
  $('line').style.width = `${c.progress * 100}%`;
  setText($('focus'), hms(model.day(now, now).focus));
}
function render() {
  const now = Date.now(), c = countdown(now), today = model.day(now, now);
  document.body.classList.toggle('paused', !!c.session && !c.running);
  setText($('toggle'), !c.session ? 'Start' : c.running ? 'Pause' : 'Resume');
  $('end').hidden = !c.session;
  $('marks').replaceChildren(...today.sessions.map((s) => el('span', { className: `mark ${s.kind}` })));
  setText($('count'), String(today.completed));
  $('count').title = 'Sessions completed today';
  $('count').setAttribute('aria-label', `${today.completed} sessions completed today`);
  drawChecklist($('open'), $('done'), false);
  drawGap($('gap'));
  tick();
}

$('toggle').onclick = toggleTimer;
$('end').onclick = () => act('end');
$('expand').onclick = () => invoke('show', { view: 'dashboard' });
$('hide').onclick = () => invoke('show', { view: 'hidden' });
$('gap-keep').onclick = () => act('keepGap');
$('gap-discard').onclick = () => act('discardGap');
wireEntry($('scroll'));
wireSpace();

// The panel only takes the keyboard while a text field is in use, and gives
// it back to the app underneath as soon as it is not.
const FIELD = 'input, [contenteditable]';
const release = () => { document.activeElement?.blur(); invoke('typing', { on: false }); };
addEventListener('pointerdown', (e) => {
  if (e.target.closest(FIELD)) invoke('typing', { on: true });
  else if (document.activeElement?.matches(FIELD)) release();
}, true);
addEventListener('keydown', (e) => {
  if (e.key === 'Escape' || (e.key === 'Enter' && !e.shiftKey && e.target.isContentEditable)) setTimeout(release);
});

// Drag from anywhere that is not a control; double-click opens the dashboard.
addEventListener('mousedown', (e) => {
  if (e.button !== 0 || e.target.closest('button, input, .task')) return;
  if (e.detail === 2) invoke('show', { view: 'dashboard' });
  else invoke('drag_widget');
});
addEventListener('contextmenu', (e) => { if (!e.target.closest(FIELD)) e.preventDefault(); });

connect({ render, tick, onError: (e) => toast(e) });
