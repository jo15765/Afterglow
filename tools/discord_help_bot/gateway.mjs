import { existsSync, readFileSync } from 'node:fs';
import { Client, Events, GatewayIntentBits, Options, PermissionFlagsBits } from 'discord.js';
import entries from './guide.json' with { type: 'json' };
import { createAutoResponder } from './auto-reply.mjs';
import { createBugRedirect } from './bug-redirect.mjs';
import { COMMAND as SUGGEST_COMMAND, REVIEW_TAG, createSuggest } from './suggest.mjs';

// Optional jobs, each in one channel:
// - DISCORD_HELP_CHANNEL_ID: guide answers (pulled by the owner 2026-11-11, off on the VPS).
// - DISCORD_BUGS_CHANNEL_ID: the GitHub link in #bugs-issues-report (2026-11-21).
// - DISCORD_SUGGEST_FORUM_ID (or settings.json "suggestForumId"): /suggest posts in the
//   #suggestions forum (2026-11-30). settings.json sits beside this file, so the VPS only needs
//   a restart, not a new container.
const settingsFile = new URL('./settings.json', import.meta.url);
let settings = {};
if (existsSync(settingsFile)) {
  try { settings = JSON.parse(readFileSync(settingsFile, 'utf8')); }
  catch { throw new Error('settings.json is not valid JSON.'); }
}
const guildId = process.env.DISCORD_GUILD_ID;
const helpChannelId = process.env.DISCORD_HELP_CHANNEL_ID || '';
const bugsChannelId = process.env.DISCORD_BUGS_CHANNEL_ID || '';
const suggestForumId = process.env.DISCORD_SUGGEST_FORUM_ID || settings.suggestForumId || '';
const snowflake = id => /^\d{17,22}$/.test(id);
const configured = [helpChannelId, bugsChannelId, suggestForumId].filter(Boolean);
if (!snowflake(guildId ?? '') || !configured.length || !configured.every(snowflake)) {
  throw new Error('Configure a server ID and a help channel, bugs channel and/or suggestions forum ID.');
}
// File is provisioned privately by the owner; never log its contents or errors.
let token;
try { token = readFileSync(process.env.DISCORD_TOKEN_FILE ?? '/run/secrets/discord-bot-token', 'utf8').trim(); }
catch { throw new Error('Bot token file is not available.'); }
if (!token || /\s/.test(token)) throw new Error('Bot token file is empty or invalid.');

// Message text is only needed for guide answers; the bugs reply never reads it.
const intents = [GatewayIntentBits.Guilds, GatewayIntentBits.GuildMessages];
if (helpChannelId) intents.push(GatewayIntentBits.MessageContent);
const client = new Client({
  intents,
  allowedMentions: { parse: [], repliedUser: false },
  makeCache: Options.cacheWithLimits({ ...Options.DefaultMakeCacheSettings, MessageManager: 0 }),
});
const handlers = [];
if (helpChannelId) handlers.push(createAutoResponder({ entries, guildId, channelId: helpChannelId }));
if (bugsChannelId) {
  handlers.push(createBugRedirect({
    guildId, channelId: bugsChannelId,
    isStaff: m => Boolean(m.member?.permissions?.has(PermissionFlagsBits.ManageMessages)),
  }));
}
const isStaff = i => Boolean(i.memberPermissions?.has(PermissionFlagsBits.ManageMessages));
const suggest = suggestForumId
  ? createSuggest({ guildId, forum: () => client.channels.fetch(suggestForumId), isStaff })
  : null;
let connected = false;

async function checkChannel(ready, id, label) {
  try {
    const channel = await ready.channels.fetch(id);
    if (channel?.guildId !== guildId) {
      console.error(`Configured ${label} channel does not belong to the configured server.`);
      return;
    }
    const permissions = channel.permissionsFor(ready.user);
    if (!permissions?.has([PermissionFlagsBits.ViewChannel, PermissionFlagsBits.SendMessages,
      PermissionFlagsBits.ReadMessageHistory])) {
      console.error(`${label} channel permissions missing: View Channel, Send Messages or Read Message History.`);
      return;
    }
    console.log(`${label} channel access verified.`);
  } catch {
    console.error(`${label} channel unavailable: check channel ID and View Channel permission.`);
  }
}

client.once(Events.ClientReady, async ready => {
  if (process.env.DISCORD_APPLICATION_ID && ready.user.id !== process.env.DISCORD_APPLICATION_ID) {
    console.error('Token belongs to a different bot application.');
    client.destroy();
    process.exitCode = 1;
    return;
  }
  connected = true;
  console.log(`VesperTV bot connected; ${handlers.length} channel job(s) enabled.`);
  // Log only configuration/access status, never credentials or message content.
  if (!ready.guilds.cache.has(guildId)) {
    console.error('Configured server unavailable: install this application with the bot scope.');
    return;
  }
  if (helpChannelId) await checkChannel(ready, helpChannelId, 'Help');
  if (bugsChannelId) await checkChannel(ready, bugsChannelId, 'Bugs');
  if (suggest) await setUpSuggest(ready);
});

// /suggest: the server's command list becomes [/suggest] (the old HTTP /howto server is gone);
// says what would stop it from working.
async function setUpSuggest(ready) {
  try {
    const app = await ready.application.fetch();
    if (app.interactionsEndpointURL) {
      console.error('The app has an Interactions Endpoint URL: /suggest goes there, not to this bot. '
        + 'Clear it in the Developer Portal (General Information).');
    }
    await ready.application.commands.set([SUGGEST_COMMAND], guildId);
    console.log('/suggest registered.');
  } catch {
    console.error('/suggest could not be registered (applications.commands scope?).');
  }
  try {
    const forum = await ready.channels.fetch(suggestForumId);
    if (forum?.guildId !== guildId) {
      console.error('Configured suggestions forum does not belong to the configured server.');
      return;
    }
    const permissions = forum.permissionsFor(ready.user);
    const needed = [PermissionFlagsBits.ViewChannel, PermissionFlagsBits.SendMessages,
      PermissionFlagsBits.SendMessagesInThreads, PermissionFlagsBits.AddReactions,
      PermissionFlagsBits.ReadMessageHistory];
    if (!permissions?.has(needed)) {
      console.error('Suggestions forum permissions missing: View Channel, Create Posts, Send Messages '
        + 'in Threads, Add Reactions or Read Message History.');
      return;
    }
    const tag = forum.availableTags?.find(t => t.name.toLowerCase() === REVIEW_TAG);
    if (!tag) console.error('Suggestions forum has no "Under review" tag: posts go up without one.');
    else if (tag.moderated && !permissions.has(PermissionFlagsBits.ManageThreads)) {
      console.error('"Under review" is a moderators-only tag: give the bot Manage Threads in the forum.');
    }
    console.log('Suggestions forum access verified.');
  } catch {
    console.error('Suggestions forum unavailable: check its ID and View Channel permission.');
  }
}

client.on(Events.InteractionCreate, async interaction => {
  if (!connected || !suggest) return;
  try {
    await suggest(interaction);
  } catch {
    console.error('Suggest: interaction failed.');
  }
});
client.on(Events.MessageCreate, async message => {
  if (!connected) return;
  for (const handle of handlers) {
    try {
      if (await handle(message)) return;
    } catch {
      console.error('Reply failed; check channel permissions.');
      return;
    }
  }
});
client.on(Events.Error, () => console.error('Discord connection error; check bot configuration.'));
client.on(Events.ShardError, () => console.error('Discord gateway error.'));
try { await client.login(token); }
catch {
  console.error('Discord login failed. Check the token (and Message Content Intent for guide answers).');
  client.destroy();
  process.exitCode = 1;
}
for (const signal of ['SIGTERM', 'SIGINT']) process.on(signal, () => { client.destroy(); process.exit(0); });
