// Curated search only: no model, paid API, account data, or generated advice.
const STOP = new Set('a an and are can could do does for from get go how i in is it me my of on please the this to use we what where with you your'.split(' '));
const ALIASES = new Map(Object.entries({
  favourites: 'favorite', favourite: 'favorite', favorites: 'favorite',
  reminders: 'reminder', remindee: 'reminder', pill: 'reminder',
  channels: 'channel', groups: 'group', subtitles: 'subtitle',
  program: 'programme', programs: 'programme', programmes: 'programme', restart: 'start', access: 'watch',
  shows: 'show', movies: 'movie', episodes: 'episode',
  disable: 'hide', disabled: 'hide', remove: 'hide',
  recording: 'record', recordings: 'record',
  cacher: 'hide', rappel: 'reminder', reprise: 'resume',
}));
// A topic's bare name asks for its overview, not for whichever of its rows
// happens to have the shortest title.
const TOPICS = new Map([['catchup', ['watch', 'catchup']]]);
// Discord mentions aren't part of the question ("@everyone" found rows
// that say "everyone").
const MENTIONS = /@everyone|@here|<[@#][!&]?\d+>/g;

function words(value) {
  return String(value).normalize('NFKD').replace(/[\u0300-\u036f]/g, '')
    .toLowerCase().replace(/\bcatch[\s\u2010-\u2015-]*up\b/g, 'catchup')
    .replace(/turn\s+off/g, 'hide')
    .replace(/[^a-z0-9]+/g, ' ').trim().split(/\s+/)
    .filter(word => word && !STOP.has(word)).map(word => ALIASES.get(word) ?? word);
}

export function searchGuide(entries, question, limit = 3) {
  const asked = [...new Set(words(String(question).slice(0, 500).replace(MENTIONS, ' ')))];
  const query = (asked.length === 1 && TOPICS.get(asked[0])) || asked;
  if (!query.length) return [];
  return entries.map(entry => {
    const title = words(entry.title);
    const controls = new Set(words(entry.controls));
    const body = new Set(words(entry.answer));
    let score = 0, hits = 0;
    for (const word of query) {
      const weight = title.includes(word) ? 5 : controls.has(word) ? 2 : body.has(word) ? 1 : 0;
      score += weight;
      if (weight) hits++;
    }
    if (query.join(' ') === title.join(' ')) score += 10;
    // How much of the title the question names: on a tie, "Sync device
    // limit" beats a longer title that only mentions a device limit.
    const share = title.length ? title.filter(word => query.includes(word)).length / title.length : 0;
    return { entry, score, share, coverage: hits / query.length };
  }).filter(result => result.score > 0 && result.coverage >= 0.6)
    .sort((a, b) => b.score - a.score || b.coverage - a.coverage || b.share - a.share || a.entry.id.localeCompare(b.entry.id))
    .slice(0, Math.min(3, Math.max(1, limit)));
}

export function guideReply(entries, question) {
  const results = searchGuide(entries, question);
  if (!results.length) {
    return {
      content: 'I could not find a clear answer in the VesperTV remote guide. Try a short topic such as “hide resume reminder”, “subtitles”, or “move a channel”.\n<https://vespertv.app/remote.html>',
      allowed_mentions: { parse: [] },
    };
  }
  const first = results[0].entry;
  let content = `**${first.title}**\n${first.controls}\n\n${first.answer}\n\nGuide: <${first.url}>`;
  const more = results.slice(1).map(({ entry }) => `• [${entry.title}](${entry.url})`).join('\n');
  if (more && content.length + more.length < 1850) content += `\n\nOther guide matches:\n${more}`;
  if (content.length > 1950) {
    content = `**${first.title}**\n${first.answer.slice(0, 1400)}…\n\nFull instructions: <${first.url}>`;
  }
  return { content, allowed_mentions: { parse: [] } };
}
