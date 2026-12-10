// /suggest: a short form whose answer becomes a post in the #suggestions forum (owner, 2026-11-30).
// The forum is set so members can't make posts themselves: every suggestion comes through here
// with the same shape, the "Under review" tag, 👍 / 👎 votes, and its author added to the post.
// Before posting, up to 3 existing posts with a similar title are shown with Post anyway / Cancel.
// No discord.js import (raw API shapes) so the tests run without node_modules.

export const COMMAND = {
  name: 'suggest',
  description: 'Suggest a feature or a change for VesperTV',
  // Server only (no DMs, no user installs).
  contexts: [0],
  integration_types: [0],
};

export const MODAL_ID = 'suggest:modal';
export const COOLDOWN_MS = 10 * 60 * 1000;
export const DRAFT_MS = 15 * 60 * 1000;
export const REVIEW_TAG = 'under review';
const EPHEMERAL = 64;

export const LIMITS = { title: 90, details: 1500, devices: 100 };

/** The form /suggest opens (raw API modal). */
export function suggestModal() {
  const input = (id, label, style, min, max, required, placeholder) => ({
    type: 1,
    components: [{
      type: 4, custom_id: id, label, style, min_length: min, max_length: max, required, placeholder,
    }],
  });
  return {
    custom_id: MODAL_ID,
    title: 'Suggest something for VesperTV',
    components: [
      input('title', 'Short title', 1, 5, LIMITS.title, true, 'e.g. Picture-in-picture in Multiview'),
      input('details', 'What should it do?', 2, 10, LIMITS.details, true,
        'What you want, how it would work, why it helps.'),
      input('devices', 'Which devices? (optional)', 1, 0, LIMITS.devices, false,
        'e.g. Android TV box, Fire Stick, Apple TV, iPhone, Windows'),
    ],
  };
}

// Words that say nothing about what a suggestion is about.
const STOP = new Set(('a an the to for and or of in on at with by from into as is are be been it its this that '
  + 'these those i we you my our your me can could would should please add adding added option options '
  + 'feature features support allow allowing able ability way more new make let vespertv app '
  + 'when where how what which there their them have has want like need also just only all any some '
  + 'than then so if not no do does use using get').split(' '));

/** The meaningful words of a title: lower case, no punctuation, light plural trim. */
export function wordsOf(title) {
  const words = String(title).toLowerCase().normalize('NFKD').replace(/[̀-ͯ]/g, '')
    .split(/[^a-z0-9+]+/).filter(Boolean)
    .map(w => (w.length > 3 && w.endsWith('s') && !w.endsWith('ss') ? w.slice(0, -1) : w))
    .filter(w => !STOP.has(w));
  return [...new Set(words)];
}

/**
 * Up to [limit] existing posts whose titles look like [title]: two shared words, or one long
 * word when one of the titles is only that word. [posts] = [{ id, name, url }], best first.
 */
export function similarPosts(title, posts, limit = 3) {
  const mine = wordsOf(title);
  if (!mine.length) return [];
  const scored = [];
  for (const post of posts) {
    const theirs = wordsOf(post.name);
    if (!theirs.length) continue;
    const shared = mine.filter(w => theirs.includes(w));
    const score = shared.length / Math.min(mine.length, theirs.length);
    const close = shared.length >= 2
      || (shared.length === 1 && shared[0].length >= 5 && Math.min(mine.length, theirs.length) === 1);
    if (close) scored.push({ post, score, shared: shared.length });
  }
  scored.sort((a, b) => b.shared - a.shared || b.score - a.score);
  return scored.slice(0, limit).map(s => s.post);
}

/** The post's first message. */
export function postContent({ details, devices, userId }) {
  const parts = [details.trim()];
  if (devices?.trim()) parts.push(`**Devices:** ${devices.trim()}`);
  parts.push(`Suggested by <@${userId}>`);
  return parts.join('\n\n');
}

/** One line per similar post, for the "these look similar" message. */
export function similarText(posts) {
  return ['These suggestions look similar. Vote 👍 on one of them, or post yours anyway:',
    ...posts.map(p => `• ${p.url ? `[${p.name}](${p.url})` : p.name}`)].join('\n');
}

/**
 * The /suggest job. [forum] = () => the forum channel (discord.js ForumChannel or a fake with
 * the same calls); [isStaff] = interaction => true for moderators (no cooldown).
 */
export function createSuggest({ guildId, forum, isStaff = () => false, now = () => Date.now(),
  log = console }) {
  const lastPost = new Map();
  const drafts = new Map();

  function cooldownLeft(interaction) {
    if (isStaff(interaction)) return 0;
    const at = lastPost.get(interaction.user.id);
    return at == null ? 0 : Math.max(0, at + COOLDOWN_MS - now());
  }

  async function existingPosts(channel) {
    const posts = [];
    const add = threads => {
      for (const t of threads?.values?.() ?? []) {
        if (t.parentId && t.parentId !== channel.id) continue;
        posts.push({ id: t.id, name: t.name, url: t.url });
      }
    };
    try { add((await channel.threads.fetchActive())?.threads); } catch {}
    try { add((await channel.threads.fetchArchived({ type: 'public', limit: 100 }))?.threads); } catch {}
    return posts;
  }

  async function post(draft) {
    const channel = await forum();
    const tag = (channel.availableTags ?? []).find(t => t.name.toLowerCase() === REVIEW_TAG);
    const message = {
      content: postContent(draft),
      allowedMentions: { parse: [] },
    };
    let thread;
    try {
      thread = await channel.threads.create({
        name: draft.title, message, appliedTags: tag ? [tag.id] : [],
      });
    } catch (error) {
      // A moderator-only tag needs Manage Threads: post without it rather than not at all.
      if (!tag) throw error;
      log.error(`Suggest: posting with the ${tag.name} tag failed (${error?.code ?? 'error'}), `
        + 'posting without it.');
      thread = await channel.threads.create({ name: draft.title, message, appliedTags: [] });
    }
    try {
      const starter = await thread.fetchStarterMessage();
      await starter.react('👍');
      await starter.react('👎');
    } catch { log.error('Suggest: votes not added (Add Reactions missing?).'); }
    try { await thread.members.add(draft.userId); } catch {}
    lastPost.set(draft.userId, now());
    log.log('Suggest: posted a suggestion.');
    return thread;
  }

  function forget() {
    for (const [key, d] of drafts) if (now() - d.at > DRAFT_MS) drafts.delete(key);
  }

  const buttons = key => [{
    type: 1,
    components: [
      { type: 2, style: 1, label: 'Post anyway', custom_id: `suggest:post:${key}` },
      { type: 2, style: 2, label: 'Cancel', custom_id: `suggest:cancel:${key}` },
    ],
  }];

  async function postAndSay(interaction, draft) {
    try {
      const thread = await post(draft);
      await interaction.editReply({ content: `Thanks! Your suggestion is up: ${thread.url}`,
        components: [] });
    } catch (error) {
      log.error(`Suggest: posting failed (${error?.code ?? 'error'}); check the forum permissions.`);
      await interaction.editReply({
        content: "Your suggestion couldn't be posted right now. Please tell a moderator.",
        components: [],
      });
    }
  }

  /** True when [interaction] was /suggest's. */
  return async function handle(interaction) {
    if (interaction.guildId !== guildId) return false;
    if (interaction.isChatInputCommand?.() && interaction.commandName === COMMAND.name) {
      const left = cooldownLeft(interaction);
      if (left > 0) {
        const minutes = Math.ceil(left / 60000);
        await interaction.reply({
          content: `You can suggest again in ${minutes} minute${minutes === 1 ? '' : 's'}.`,
          flags: EPHEMERAL,
        });
        return true;
      }
      await interaction.showModal(suggestModal());
      return true;
    }
    if (interaction.isModalSubmit?.() && interaction.customId === MODAL_ID) {
      await interaction.deferReply({ flags: EPHEMERAL });
      const field = id => {
        try { return interaction.fields.getTextInputValue(id) ?? ''; } catch { return ''; }
      };
      const draft = {
        title: field('title').trim().replace(/\s+/g, ' ').slice(0, LIMITS.title),
        details: field('details').slice(0, LIMITS.details),
        devices: field('devices').slice(0, LIMITS.devices),
        userId: interaction.user.id,
        at: now(),
      };
      let similar = [];
      try { similar = similarPosts(draft.title, await existingPosts(await forum())); } catch {}
      if (similar.length) {
        forget();
        drafts.set(interaction.id, draft);
        await interaction.editReply({ content: similarText(similar), components: buttons(interaction.id) });
        return true;
      }
      await postAndSay(interaction, draft);
      return true;
    }
    if (interaction.isButton?.() && interaction.customId?.startsWith('suggest:')) {
      const [, action, key] = interaction.customId.split(':');
      const draft = drafts.get(key);
      drafts.delete(key);
      if (action === 'cancel') {
        await interaction.update({ content: 'Cancelled: nothing was posted.', components: [] });
        return true;
      }
      if (!draft || draft.userId !== interaction.user.id || now() - draft.at > DRAFT_MS) {
        await interaction.update({ content: 'This draft expired. Use /suggest again.', components: [] });
        return true;
      }
      await interaction.update({ content: 'Posting…', components: [] });
      await postAndSay(interaction, draft);
      return true;
    }
    return false;
  };
}
