import test from 'node:test';
import assert from 'node:assert/strict';
import {
  COMMAND, COOLDOWN_MS, MODAL_ID, createSuggest, postContent, similarPosts, suggestModal, wordsOf,
} from './suggest.mjs';

function threads(list) {
  return { values: () => list.values() };
}

function fixture({ existing = [], staff = false, failTagOnce = false } = {}) {
  let clock = 1_000_000;
  const created = [];
  const reactions = [];
  const members = [];
  let tagFailures = failTagOnce ? 1 : 0;
  const forum = {
    id: 'forum',
    availableTags: [{ id: 'tag-review', name: 'Under review' }, { id: 'tag-done', name: 'Done' }],
    threads: {
      fetchActive: async () => ({ threads: threads(existing.filter(t => !t.archived)) }),
      fetchArchived: async () => ({ threads: threads(existing.filter(t => t.archived)) }),
      create: async data => {
        if (data.appliedTags.length && tagFailures > 0) {
          tagFailures--;
          throw Object.assign(new Error('Missing Permissions'), { code: 50013 });
        }
        created.push(data);
        const id = `post${created.length}`;
        return {
          id, url: `https://discord.com/channels/server/${id}`,
          fetchStarterMessage: async () => ({ react: async e => reactions.push(e) }),
          members: { add: async id2 => members.push(id2) },
        };
      },
    },
  };
  const logs = [];
  const handle = createSuggest({
    guildId: 'server', forum: async () => forum, isStaff: () => staff, now: () => clock,
    log: { log: m => logs.push(m), error: m => logs.push(m) },
  });
  const replies = [];
  const base = (extra = {}) => ({
    id: `i${Math.random()}`, guildId: 'server', user: { id: 'person' },
    isChatInputCommand: () => false, isModalSubmit: () => false, isButton: () => false,
    reply: async d => replies.push(['reply', d]),
    showModal: async d => replies.push(['modal', d]),
    deferReply: async d => replies.push(['defer', d]),
    editReply: async d => replies.push(['edit', d]),
    update: async d => replies.push(['update', d]),
    ...extra,
  });
  const command = extra => base({ isChatInputCommand: () => true, commandName: 'suggest', ...extra });
  const submit = (fields, extra) => base({
    isModalSubmit: () => true, customId: MODAL_ID,
    fields: { getTextInputValue: id => fields[id] ?? '' }, ...extra,
  });
  const button = (customId, extra) => base({ isButton: () => true, customId, ...extra });
  return {
    handle, command, submit, button, replies, created, reactions, members, logs,
    advance: ms => { clock += ms; },
  };
}

test('the command and its form', () => {
  assert.equal(COMMAND.name, 'suggest');
  const modal = suggestModal();
  assert.equal(modal.custom_id, MODAL_ID);
  const inputs = modal.components.map(row => row.components[0]);
  assert.deepEqual(inputs.map(i => i.custom_id), ['title', 'details', 'devices']);
  assert.deepEqual(inputs.map(i => i.required), [true, true, false]);
  assert.ok(modal.title.length <= 45, 'Discord caps a modal title at 45 characters');
  for (const i of inputs) assert.ok(i.label.length <= 45);
});

test('titles are compared by their meaningful words', () => {
  assert.deepEqual(wordsOf('Add an option for Picture-in-Picture in Multiview!'),
    ['picture', 'multiview']);
  const posts = [
    { id: '1', name: 'Multiview picture in picture mode' },
    { id: '2', name: 'Dark theme for the guide' },
    { id: '3', name: 'Multiview presets' },
    { id: '4', name: 'Subtitles' },
  ];
  assert.deepEqual(similarPosts('PiP in multiview (picture in picture)', posts).map(p => p.id),
    ['1']);
  // One long shared word is enough when a title is short.
  assert.deepEqual(similarPosts('Subtitles', posts).map(p => p.id), ['4']);
  assert.deepEqual(similarPosts('Faster channel zapping', posts), []);
});

test('the post credits its author without pinging, devices only when given', () => {
  assert.equal(postContent({ details: ' Please add it. ', devices: '', userId: '42' }),
    'Please add it.\n\nSuggested by <@42>');
  assert.match(postContent({ details: 'x', devices: 'Apple TV', userId: '42' }),
    /\*\*Devices:\*\* Apple TV/);
});

test('/suggest opens the form, a new idea is posted with the tag, votes and its author', async () => {
  const f = fixture();
  assert.equal(await f.handle(f.command()), true);
  assert.equal(f.replies[0][0], 'modal');
  assert.equal(await f.handle(f.submit({
    title: 'Sleep timer', details: 'Turn off after 30 minutes', devices: 'Fire Stick' })), true);
  assert.equal(f.created.length, 1);
  assert.equal(f.created[0].name, 'Sleep timer');
  assert.deepEqual(f.created[0].appliedTags, ['tag-review']);
  assert.deepEqual(f.created[0].message.allowedMentions, { parse: [] });
  assert.match(f.created[0].message.content, /Suggested by <@person>/);
  assert.deepEqual(f.reactions, ['👍', '👎']);
  assert.deepEqual(f.members, ['person']);
  const last = f.replies.at(-1);
  assert.equal(last[0], 'edit');
  assert.match(last[1].content, /post1/);
  // Ten minutes before the next one.
  await f.handle(f.command());
  assert.match(f.replies.at(-1)[1].content, /again in 10 minutes/);
  f.advance(COOLDOWN_MS);
  await f.handle(f.command());
  assert.equal(f.replies.at(-1)[0], 'modal');
});

test('a similar idea shows the existing posts first; Post anyway / Cancel', async () => {
  const existing = [{ id: 't1', name: 'Sleep timer for live TV', url: 'https://d/t1' },
    { id: 't2', name: 'Old sleep timer idea', url: 'https://d/t2', archived: true }];
  const f = fixture({ existing });
  const submit = f.submit({ title: 'A sleep timer please', details: 'Turn off after an hour' });
  await f.handle(submit);
  assert.equal(f.created.length, 0);
  const shown = f.replies.at(-1)[1];
  assert.match(shown.content, /Sleep timer for live TV/);
  assert.match(shown.content, /Old sleep timer idea/);
  const [post, cancel] = shown.components[0].components.map(c => c.custom_id);
  assert.match(post, /^suggest:post:/);
  // Someone else can't post the draft; the author can.
  await f.handle(f.button(post, { user: { id: 'other' } }));
  assert.equal(f.created.length, 0);
  await f.handle(f.submit({ title: 'A sleep timer please', details: 'again' }));
  const again = f.replies.at(-1)[1].components[0].components.map(c => c.custom_id);
  await f.handle(f.button(again[0]));
  assert.equal(f.created.length, 1);
  assert.match(f.replies.at(-1)[1].content, /Thanks!/);
  // Cancel posts nothing.
  await f.handle(f.button(cancel));
  assert.equal(f.created.length, 1);
  assert.match(f.replies.at(-1)[1].content, /Cancelled/);
});

test('a moderators-only tag the bot can\'t set: posted without it', async () => {
  const f = fixture({ failTagOnce: true });
  await f.handle(f.submit({ title: 'Bigger clock', details: 'On the guide' }));
  assert.equal(f.created.length, 1);
  assert.deepEqual(f.created[0].appliedTags, []);
  assert.ok(f.logs.some(l => /posting without it/.test(l)));
});

test('other servers and other interactions are left alone; staff skip the cooldown', async () => {
  const f = fixture({ staff: true });
  assert.equal(await f.handle(f.command({ guildId: 'elsewhere' })), false);
  assert.equal(await f.handle(f.command({ commandName: 'howto' })), false);
  await f.handle(f.submit({ title: 'One', details: 'first idea here' }));
  await f.handle(f.command());
  assert.equal(f.replies.at(-1)[0], 'modal');
});
