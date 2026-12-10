import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';

// The playlist editor page's Favourites tab (Thefibertek, Discord 2026-12-05:
// "edit my channels list and order in the FAVORITE group"): the TV's list,
// an order saved in one go, ✕ / Add / unstar group applied at once with Undo,
// and a channel listed only through its starred group never "removed" by a
// call that would star it.
const html = fs.readFileSync(new URL('../assets/editor/editor.html', import.meta.url), 'utf8');
const script = html.match(/<script>([\s\S]*?)<\/script>/)[1];

const ITEMS = [
  {id: 'p::cnn', n: 'CNN', pl: 'p', pn: 'Home', g: 'NEWS', via: 'star'},
  {id: 'q::itv', n: 'ITV', pl: 'q', pn: 'Other', g: 'UK', via: 'star', group: 'UK'},
  {id: 'q::espn', n: 'ESPN', pl: 'q', pn: 'Other', g: 'SPORTS', via: 'group', group: 'SPORTS'},
];
const PLAYLISTS = [{id: 'p', name: 'Home'}, {id: 'q', name: 'Other'}];
const list = (items, extra = {}) => ({mix: false, sort: 'original', total: items.length, playlists: PLAYLISTS, items, ...extra});
const settle = () => new Promise(r => setTimeout(r, 0));

function page() {
  const nodes = new Map(), listeners = new Map(), calls = [];
  let respond = async () => ({}), confirmed = true, answer = '';
  const node = id => {
    if (!nodes.has(id)) nodes.set(id, {value: '', textContent: '', innerHTML: '', className: '', disabled: false,
      checked: false, style: {}, dataset: {}, options: [], children: [], setAttribute() {}, querySelectorAll: () => [],
      addEventListener(type, fn) { const k = id + ':' + type; if (!listeners.has(k)) listeners.set(k, []); listeners.get(k).push(fn); },
      classList: {on: false, toggle(_, on) { this.on = on; }, add() {}, remove() {}}});
    return nodes.get(id);
  };
  const context = vm.createContext({document: {getElementById: node, querySelectorAll: () => []},
    window: {addEventListener() {}}, location: {hash: ''}, history: {replaceState() {}},
    // The Favourites search waits 300 ms on the page; here it runs next.
    // Other timers (the stream test's poll after login) never run.
    setTimeout(fn, ms) { if (ms === 300 && typeof fn === 'function') Promise.resolve().then(fn); return 1; }, clearTimeout() {},
    alert() {}, confirm: () => confirmed, prompt: () => answer,
    fetch: async (path, options) => {
      const body = options && options.body ? JSON.parse(options.body) : null;
      calls.push({path, body, method: options && options.method});
      const r = await respond(path, body);
      // A fresh copy, like a browser's: the page reorders its list in place.
      return {status: r.status || 200, ok: !r.status || r.status === 200, json: async () => JSON.parse(JSON.stringify(r.data || r))};
    }});
  const run = source => vm.runInContext(source, context);
  run(script);
  run(`viewer='main'; pl='p'; edits={names:{},logos:{},hidden:[],shown:[],fallbacks:{},rules:[]}; data={channels:[]};`);
  return {node, run, calls, respond: fn => respond = fn, confirm: v => confirmed = v, answer: v => answer = v,
    json: source => JSON.parse(run(`JSON.stringify(${source})`)),
    // A click on an element with these data- attributes inside [id].
    click: async (id, dataset) => { for (const fn of listeners.get(id + ':click') || []) fn({target: {dataset}}); await settle(); }};
}
const names = p => p.json('fav.list.map(c => c.n)');
const posted = (p, path) => p.calls.filter(c => c.path === path && c.method === 'POST');

test('lists the TV order: group rows say which group, playlist tags, mix-off note', async () => {
  const p = page();
  p.respond(async path => path === '/api/favorites' ? list(ITEMS) : {});
  await p.run('favLoad()');
  const rows = p.node('favList').innerHTML;
  assert.ok(rows.indexOf('CNN') < rows.indexOf('ITV') && rows.indexOf('ITV') < rows.indexOf('ESPN'));
  assert.match(rows, /&#9733; group SPORTS/);
  assert.match(rows, /group &#9733; too/, 'ITV: starred, and its group is starred too');
  assert.match(rows, /<span class="tag">Home<\/span>/);
  assert.match(rows, /aria-label="Unstar its group"/);
  assert.equal(p.node('favCount').textContent, '3 favourite channels');
  assert.equal(p.node('favSave').disabled, true);
  assert.equal(p.node('favNote').style.display, '');
  assert.match(p.node('favNote').innerHTML, /Mix playlists in Favourites is off/);
  assert.match(p.node('favPl').innerHTML, /<option value="q">Other<\/option>/);
});

test('arrows, a typed place and A–Z change the draft; Save order sends every id in that order', async () => {
  const p = page();
  p.respond(async (path, body) => path === '/api/favorites/order'
    ? list(body.ids.map(id => ITEMS.find(c => c.id === id))) : list(ITEMS));
  await p.run('favLoad()');
  await p.click('favList', {favdn: '0'});
  assert.deepEqual(names(p), ['ITV', 'CNN', 'ESPN']);
  assert.equal(p.node('favSave').disabled, false);
  assert.match(p.node('favCount').textContent, /order not saved/);
  await p.click('favList', {favtop: '2'});
  assert.deepEqual(names(p), ['ESPN', 'ITV', 'CNN']);
  p.answer('3');
  await p.click('favList', {favpos: '0'});
  assert.deepEqual(names(p), ['ITV', 'CNN', 'ESPN']);
  p.run(`$('favAz').onclick()`);
  assert.deepEqual(names(p), ['CNN', 'ESPN', 'ITV']);
  await p.run(`$('favSave').onclick()`);
  assert.deepEqual(posted(p, '/api/favorites/order')[0].body, {ids: ['p::cnn', 'q::espn', 'q::itv']});
  assert.equal(p.json('fav.dirty'), false);
  assert.equal(p.node('favSave').disabled, true);
  assert.match(p.node('favMsg').innerHTML, /the TV shows this order now/);
});

test('✕ on a starred row: out at once; Undo puts it back in its place in an unsaved order', async () => {
  const p = page();
  p.respond(async path => path === '/api/favorites/remove' ? {...list([ITEMS[1], ITEMS[2]]), removed: 1, stay: [], skipped: []}
    : path === '/api/favorites/add' ? {...list(ITEMS), added: 1, unknown: [], notShown: []} : list(ITEMS));
  await p.run('favLoad()');
  await p.click('favList', {favup: '1'});  // ITV, CNN, ESPN (not saved)
  await p.click('favList', {favrm: '1'});
  assert.deepEqual(posted(p, '/api/favorites/remove')[0].body, {ids: ['p::cnn']});
  assert.deepEqual(names(p), ['ITV', 'ESPN'], 'the unsaved order stays');
  assert.equal(p.json('fav.dirty'), true);
  assert.match(p.node('favMsg').innerHTML, /CNN is out of Favourites\. <button data-favundo/);
  await p.click('favMsg', {favundo: '1'});
  assert.deepEqual(posted(p, '/api/favorites/add')[0].body, {ids: ['p::cnn']});
  assert.deepEqual(names(p), ['ITV', 'CNN', 'ESPN']);
  assert.match(p.node('favMsg').innerHTML, /CNN is back in Favourites/);
});

test('✕ on a starred-group row explains, unstars the group only when confirmed, and Undo stars it again', async () => {
  const p = page();
  p.respond(async (path, body) => path === '/api/favorites/group'
    ? {...list(body.star ? ITEMS : ITEMS.slice(0, 2)), changed: 1} : list(ITEMS));
  await p.run('favLoad()');
  p.confirm(false);
  await p.click('favList', {favrm: '2'});
  assert.equal(posted(p, '/api/favorites/group').length, 0);
  p.confirm(true);
  await p.click('favList', {favrm: '2'});
  assert.deepEqual(posted(p, '/api/favorites/group')[0].body, {pl: 'q', group: 'SPORTS', star: false});
  assert.deepEqual(names(p), ['CNN', 'ITV']);
  assert.match(p.node('favMsg').innerHTML, /SPORTS is unstarred/);
  await p.run('favUndo()');
  assert.deepEqual(posted(p, '/api/favorites/group')[1].body, {pl: 'q', group: 'SPORTS', star: true});
  assert.deepEqual(names(p), ['CNN', 'ITV', 'ESPN']);
  // Never a remove (it can't take it out) nor an add (it would star it).
  assert.equal(posted(p, '/api/favorites/remove').length + posted(p, '/api/favorites/add').length, 0);
});

test('search: Add, Star it too, or already in; Add sends the composite id and says where it went', async () => {
  const p = page();
  const found = {total: 3, results: [
    {id: 'q::cnni', n: 'CNN International', pl: 'q', pn: 'Other', g: 'NEWS'},
    {id: 'p::cnn', n: 'CNN', pl: 'p', pn: 'Home', g: 'NEWS', f: 1},
    {id: 'q::sky', n: 'Sky Sports', pl: 'q', pn: 'Other', g: 'SPORTS', gf: 1},
  ]};
  const added = {id: 'q::cnni', n: 'CNN International', pl: 'q', pn: 'Other', g: 'NEWS', via: 'star'};
  p.respond(async path => path.startsWith('/api/favorites/find') ? found
    : path === '/api/favorites/add' ? {...list([...ITEMS, added]), added: 1, unknown: [], notShown: []} : list(ITEMS));
  await p.run('favLoad()');
  p.node('favQ').value = 'cnn';
  p.node('favPl').value = 'q';
  p.run('favFind()');
  await settle(); await settle();
  assert.ok(p.calls.some(c => c.path === '/api/favorites/find?q=cnn&pl=q'));
  const rows = p.node('favResults').innerHTML;
  assert.match(rows, /CNN International[\s\S]*data-favadd="0">Add</);
  assert.match(rows, /&#9733; in Favourites/);
  assert.match(rows, /data-favadd="2"[^>]*>Star it too</);
  assert.doesNotMatch(rows, /data-favadd="1"/, 'no button on a channel already starred');
  await p.click('favResults', {favadd: '0'});
  assert.deepEqual(posted(p, '/api/favorites/add')[0].body, {ids: ['q::cnni']});
  assert.match(p.node('favMsg').innerHTML, /CNN International is in Favourites \(number 4 of 4\)/);
  assert.match(p.node('favResults').innerHTML, /CNN International[\s\S]*&#9733; in Favourites/);
  // Too short: nothing is asked.
  const before = p.calls.length;
  p.node('favQ').value = 'c';
  p.run('favFind()');
  await settle();
  assert.equal(p.calls.length, before);
  assert.equal(p.node('favResults').innerHTML, '');
});

test('notes: the TV sorts by name; a long list orders its first rows', async () => {
  const p = page();
  p.respond(async () => list(ITEMS.slice(0, 2), {mix: true, sort: 'zToA', total: 5000}));
  await p.run('favLoad()');
  const note = p.node('favNote').innerHTML;
  assert.match(note, /sorts Favourites by name \(Z–A/);
  assert.match(note, /Only the first 2 of 5000/);
  assert.doesNotMatch(note, /Mix playlists in Favourites is off/);
});

test('an unsaved order survives a tab change, not another profile', async () => {
  const p = page();
  p.respond(async () => list(ITEMS));
  await p.run(`showTab('favs')`);
  await settle();
  await p.click('favList', {favdn: '0'});
  const gets = () => p.calls.filter(c => c.path === '/api/favorites').length;
  assert.equal(gets(), 1);
  p.run(`showTab('channels')`);
  await p.run(`showTab('favs')`);
  assert.equal(gets(), 1, 'kept, not reloaded');
  assert.deepEqual(names(p), ['ITV', 'CNN', 'ESPN']);
  p.run(`viewer = 'kid'`);
  await p.run(`showTab('favs')`);
  await settle();
  assert.equal(gets(), 2);
  assert.equal(p.json('fav.dirty'), false);
  assert.deepEqual(names(p), ['CNN', 'ITV', 'ESPN']);
});

test("the TV's QR can open the Favourites tab", async () => {
  const p = page();
  p.respond(async path => path === '/api/playlists' ? {viewer: 'main', playlists: [{id: 'p', name: 'Home', count: 4, enabled: true}]}
    : path.startsWith('/api/channels') ? {channels: [], edits: {}} : list(ITEMS));
  p.node('code').value = '123456';
  await p.run(`deepLink = {tab: 'favorites'}; login()`);
  await settle();
  assert.equal(p.run('tab'), 'favs');
  assert.ok(p.calls.some(c => c.path === '/api/favorites'));
});
