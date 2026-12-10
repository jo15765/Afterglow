import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';

// The playlist editor page's Groups tab (Discord, Thefibertek, 2026-12-03):
// merging DOCUMENTARY into ENTERTAINMENT made the 40 channels disappear when a
// hidden group already had the merged name. A shown group must never vanish
// into a hidden one; group rename rules' titles are not sent as renames.
const html = fs.readFileSync(new URL('../assets/editor/editor.html', import.meta.url), 'utf8');
const script = html.match(/<script>([\s\S]*?)<\/script>/)[1];

function page(groups, order, undo = 0) {
  const nodes = new Map(), calls = [];
  let answer = '';
  const node = id => {
    if (!nodes.has(id)) nodes.set(id, {value: '', textContent: '', innerHTML: '', className: '', disabled: false,
      checked: false, style: {}, dataset: {}, options: [], children: [], addEventListener() {}, setAttribute() {},
      querySelectorAll: () => [], classList: {on: false, toggle(_, on) { this.on = on; }}});
    return nodes.get(id);
  };
  const context = vm.createContext({document: {getElementById: node, querySelectorAll: () => []},
    window: {addEventListener() {}}, location: {hash: ''}, history: {replaceState() {}},
    setTimeout() { return 1; }, clearTimeout() {},
    alert() {}, confirm: () => true, prompt: () => answer,
    fetch: async (path, options) => {
      calls.push({path, body: options && options.body ? JSON.parse(options.body) : null});
      const data = path.startsWith('/api/groups/undo') ? {ok: true, undo: 0}
        : path.startsWith('/api/groups') ? {groups, order, regions: [], undo}
        : path.startsWith('/api/channels') ? {channels: [], edits: {}} : {ok: true};
      return {status: 200, ok: true, json: async () => data};
    }});
  const run = source => vm.runInContext(source, context);
  run(script);
  run(`viewer='main'; pl='p'; gKind='tv'; edits={names:{},logos:{},hidden:[],shown:[],fallbacks:{},rules:[]};
    data={channels:[]};`);
  return {run, calls, answer: v => answer = v};
}

const saved = calls => calls.find(c => c.path.startsWith('/api/groups') && c.body).body;

test('merging into the name of a hidden group keeps the merged group shown', async () => {
  const p = page([
    {t: 'USA | ENTERTAINMENT', d: 'USA | ENTERTAINMENT', n: 30},
    {t: 'USA | DOCUMENTARY', d: 'USA | DOCUMENTARY', n: 40},
    {t: 'ENTERTAINMENT', d: 'ENTERTAINMENT', n: 12},
  ], [{d: 'USA | ENTERTAINMENT'}, {d: 'USA | DOCUMENTARY'}, {d: 'ENTERTAINMENT', h: 1}]);
  await p.run('loadGroups()');
  p.answer('ENTERTAINMENT');
  p.run(`groupSel = new Set(['USA | ENTERTAINMENT', 'USA | DOCUMENTARY']); $('mergeGroups').onclick();`);
  await p.run(`$('saveGroups').onclick()`);
  const body = saved(p.calls);
  assert.deepEqual(body.names, {'USA | ENTERTAINMENT': 'ENTERTAINMENT', 'USA | DOCUMENTARY': 'ENTERTAINMENT'});
  assert.deepEqual(body.hidden, [], 'the shown groups win over the hidden ENTERTAINMENT');
  assert.equal(body.order[0], 'ENTERTAINMENT');
});

test('a hidden merged group stays hidden when every part was hidden', async () => {
  const p = page([
    {t: 'A', d: 'A', n: 1}, {t: 'B', d: 'B', n: 1}, {t: 'C', d: 'C', n: 1},
  ], [{d: 'C'}, {d: 'A', h: 1}, {d: 'B', h: 1}]);
  await p.run('loadGroups()');
  // B typed with A's name (the other way to merge), both hidden.
  p.run(`for (const g of groupData.groups) if (g.t === 'B') g.d = 'A';`);
  await p.run(`$('saveGroups').onclick()`);
  assert.deepEqual(saved(p.calls).hidden, ['A']);
});

test('titles from group rename rules are not sent as renames', async () => {
  const p = page([
    {t: 'USA | NEWS', d: 'NEWS', r: 'NEWS', n: 3},
    {t: 'USA | KIDS', d: 'USA | KIDS', r: 'KIDS', n: 2},
    {t: 'UK | NEWS', d: 'UK | NEWS', n: 1},
  ], [{d: 'NEWS'}, {d: 'USA | KIDS'}, {d: 'UK | NEWS'}]);
  await p.run('loadGroups()');
  await p.run(`$('saveGroups').onclick()`);
  assert.deepEqual(saved(p.calls).names, {'USA | KIDS': 'USA | KIDS'},
    'the provider\'s own name despite the rule is a rename; the rule\'s title is not');
});

test('Undo takes back unsaved steps one by one, then the last save', async () => {
  const p = page([
    {t: 'A', d: 'A', n: 1}, {t: 'B', d: 'B', n: 1}, {t: 'C', d: 'C', n: 1},
  ], [{d: 'A'}, {d: 'B'}, {d: 'C'}]);
  await p.run('loadGroups()');
  p.answer('AB');
  p.run(`groupSel = new Set(['A', 'B']); $('mergeGroups').onclick();`);
  p.run(`groupHidden.add('C'); renderGroups();`);
  assert.deepEqual(p.run('JSON.stringify([...groupHidden])'), '["C"]');
  await p.run(`$('gUndo').onclick()`);
  assert.equal(p.run('JSON.stringify([...groupHidden])'), '[]', 'the hide went first');
  assert.equal(p.run('shownOf("A")'), 'AB');
  await p.run(`$('gUndo').onclick()`);
  assert.equal(p.run('shownOf("A")'), 'A', 'then the merge');
  assert.equal(p.run('JSON.stringify(groupOrder)'), '["A","B","C"]');
  // Nothing unsaved and no save to take back: nothing is sent.
  const before = p.calls.length;
  await p.run(`$('gUndo').onclick()`);
  assert.equal(p.calls.filter(c => c.path.startsWith('/api/groups/undo')).length, 0);
  assert.equal(p.calls.length, before);
});

test('with nothing unsaved, Undo asks the TV to take back the last save', async () => {
  const p = page([{t: 'A', d: 'AB', n: 1}, {t: 'B', d: 'AB', n: 1}], [{d: 'AB'}], 1);
  await p.run('loadGroups()');
  await p.run(`$('gUndo').onclick()`);
  assert.ok(p.calls.some(c => c.path === '/api/groups/undo?pl=p'));
});
