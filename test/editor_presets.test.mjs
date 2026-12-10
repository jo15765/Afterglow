import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';

// The playlist editor page's Rules & cleanup > Clean-up preset menu (owner,
// 2026-12-04, from Nuvio One's list): a preset adds its rules once, as
// ordinary rules the viewer can preview, change or delete.
const html = fs.readFileSync(new URL('../assets/editor/editor.html', import.meta.url), 'utf8');
const script = html.match(/<script>([\s\S]*?)<\/script>/)[1];

function page() {
  const nodes = new Map();
  const node = id => {
    if (!nodes.has(id)) nodes.set(id, {value: '', textContent: '', innerHTML: '', className: '', disabled: false,
      checked: false, style: {}, dataset: {}, options: [], children: [], addEventListener() {}, setAttribute() {},
      querySelectorAll: () => [], classList: {on: false, toggle(_, on) { this.on = on; }}});
    return nodes.get(id);
  };
  const context = vm.createContext({document: {getElementById: node, querySelectorAll: () => []},
    window: {addEventListener() {}}, location: {hash: ''}, history: {replaceState() {}},
    setTimeout() { return 1; }, clearTimeout() {}, alert() {}, confirm: () => true, prompt: () => '',
    fetch: async () => ({status: 200, ok: true, json: async () => ({channels: [], edits: {}})})});
  const run = source => vm.runInContext(source, context);
  run(script);
  run(`viewer='main'; pl='p'; edits={names:{},logos:{},hidden:[],shown:[],fallbacks:{},rules:[]};
    data={channels:[]};`);
  return {run, node};
}

const presets = [
  {id: 'quality', label: 'Remove quality tags', rules: [
    {type: 'replace', find: 'HD', regex: true},
    {type: 'replace', find: '\\(\\s*\\)', regex: true}]},
  {id: 'country_groups', label: 'Remove country tags from group names', rules: [
    {type: 'replace', find: '^US\\|', regex: true, field: 'group'}]},
];

test('the menu lists the presets; one adds its rules once', () => {
  const {run, node} = page();
  run(`renderPresets(${JSON.stringify(presets)})`);
  assert.match(node('addPreset').innerHTML, /Remove quality tags/);
  assert.match(node('addPreset').innerHTML, /Remove country tags from group names/);
  assert.equal(run(`addPreset('quality')`), 2);
  assert.equal(run('edits.rules.length'), 2);
  assert.equal(run(`edits.rules[0].replace`), '');
  assert.equal(run(`edits.rules[0].regex`), true);
  // Again: nothing doubled.
  assert.equal(run(`addPreset('quality')`), 0);
  assert.equal(run('edits.rules.length'), 2);
  // A group rule keeps its field.
  assert.equal(run(`addPreset('country_groups')`), 1);
  assert.equal(run(`edits.rules[2].field`), 'group');
  assert.equal(run(`addPreset('nope')`), 0);
});
