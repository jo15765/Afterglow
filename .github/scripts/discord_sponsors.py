"""Thank new GitHub sponsors in Discord #general.

Used by .github/workflows/sponsors-discord.yml (owner, 2026-11-30: GitHub
Sponsors' emails go to an inbox the Liberapay thank-you bot can't read, so
this asks GitHub instead). Reads the NEW_SPONSORSHIP activity of the last
week with $SPONSORS_TOKEN (a classic token of the sponsored account with the
`read:user` scope: without it GitHub hides the sponsors), posts one embed
per sponsorship it hasn't seen to $DISCORD_WEBHOOK (an organization's name
would need the read:org scope too: organizations are thanked without one), and keeps the ids it has
seen in the state file given as argv[1] (the workflow keeps it in the
Actions cache). A public sponsor is thanked by name; a private one never is.

With no state file yet (the first run, or the cache expired) only the last
24 hours are announced, so a lost cache never repeats old thanks.
`--dry-run` prints the embeds instead of posting them.

Standard library only, so the runner needs nothing installed.
"""
import json
import os
import sys
import urllib.request
from datetime import datetime, timedelta, timezone

PINK = 0xEA4AAA
SPONSORS_PAGE = 'https://github.com/sponsors/NoXqc'
LOGO = 'https://raw.githubusercontent.com/NoXqc/VesperTV/main/assets/icon/icon_flat.png'
FIRST_RUN_WINDOW = timedelta(hours=24)
KEEP_IDS = 500

QUERY = """
query {
  viewer {
    sponsorsActivities(first: 50, period: WEEK, actions: [NEW_SPONSORSHIP],
                       orderBy: {field: TIMESTAMP, direction: DESC}) {
      nodes {
        id
        timestamp
        currentPrivacyLevel
        sponsorsTier { monthlyPriceInDollars isOneTime }
        sponsor {
          __typename
          ... on User { login }
        }
      }
    }
  }
}
"""


def fetch_activities(token):
    req = urllib.request.Request(
        'https://api.github.com/graphql',
        data=json.dumps({'query': QUERY}).encode(),
        headers={
            'Authorization': f'bearer {token}',
            'Content-Type': 'application/json',
            'User-Agent': 'vespertv-sponsors',
        })
    with urllib.request.urlopen(req, timeout=30) as resp:
        body = json.load(resp)
    if body.get('errors'):
        raise SystemExit(f"GitHub answered: {body['errors'][0].get('message')}")
    nodes = body['data']['viewer']['sponsorsActivities']['nodes'] or []
    hidden = sum(1 for n in nodes if n is None)
    if hidden:
        # GitHub nulls what the token may not see.
        print(f'::warning::{hidden} sponsorship(s) hidden: the token needs the '
              'read:user scope')
    return [n for n in nodes if n]


def amount(tier):
    if not tier or tier.get('monthlyPriceInDollars') is None:
        return None
    dollars = tier['monthlyPriceInDollars']
    price = f'${dollars:,.2f}' if dollars % 1 else f'${dollars:,.0f}'
    return f'{price} one time' if tier.get('isOneTime') else f'{price} a month'


def embed(activity):
    sponsor = (activity.get('sponsor') or {}).get('login')
    public = activity.get('currentPrivacyLevel') == 'PUBLIC' and sponsor
    gift = amount(activity.get('sponsorsTier'))
    who = f'**@{sponsor}**' if public else 'to a new sponsor'
    text = f'Thank you {who} for sponsoring VesperTV'
    text += f' with **{gift}**!' if gift else '!'
    text += ('\n\nEvery bit helps keep VesperTV free, open source and '
             'ad-free for everyone.')
    out = {
        'title': '💖 New GitHub sponsor',
        'description': text,
        'url': SPONSORS_PAGE,
        'color': PINK,
        'thumbnail': {'url': LOGO},
        'footer': {'text': 'GitHub Sponsors'},
        'timestamp': activity.get('timestamp'),
    }
    if public:
        out['author'] = {
            'name': f'@{sponsor}',
            'url': f'https://github.com/{sponsor}',
            'icon_url': f'https://github.com/{sponsor}.png?size=64',
        }
    return out


def post(webhook, embed_):
    req = urllib.request.Request(
        webhook,
        data=json.dumps({
            'embeds': [embed_],
            # Never ping anyone.
            'allowed_mentions': {'parse': []},
        }).encode(),
        headers={'Content-Type': 'application/json',
                 'User-Agent': 'vespertv-sponsors'})
    with urllib.request.urlopen(req, timeout=30):
        pass


def to_announce(activities, seen, now):
    """The activities to thank, oldest first; `seen` None = first run."""
    fresh = []
    for a in activities:
        if seen is not None and a['id'] in seen:
            continue
        if seen is None:
            when = datetime.fromisoformat(a['timestamp'].replace('Z', '+00:00'))
            if now - when > FIRST_RUN_WINDOW:
                continue
        fresh.append(a)
    return list(reversed(fresh))


def main():
    args = [a for a in sys.argv[1:] if not a.startswith('--')]
    dry_run = '--dry-run' in sys.argv
    state_path = args[0] if args else '.sponsors-seen.json'
    token = os.environ.get('SPONSORS_TOKEN', '')
    webhook = os.environ.get('DISCORD_WEBHOOK', '')
    if not token or (not webhook and not dry_run):
        print('::notice::Add the SPONSORS_TOKEN and DISCORD_SPONSORS_WEBHOOK '
              'secrets to thank new sponsors in Discord.')
        return
    seen = None
    if os.path.exists(state_path):
        with open(state_path, encoding='utf-8') as f:
            seen = json.load(f)
    activities = fetch_activities(token)
    fresh = to_announce(activities, seen, datetime.now(timezone.utc))
    for a in fresh:
        e = embed(a)
        if dry_run:
            print(json.dumps(e, indent=2, ensure_ascii=False))
        else:
            post(webhook, e)
        print(f"Thanked sponsorship {a['id']} ({a.get('currentPrivacyLevel')})")
    ids = [a['id'] for a in activities] + [i for i in (seen or []) if
                                           i not in {a['id'] for a in activities}]
    changed = seen is None or set(ids) != set(seen)
    with open(state_path, 'w', encoding='utf-8') as f:
        json.dump(ids[:KEEP_IDS], f)
    out = os.environ.get('GITHUB_OUTPUT')
    if out:
        with open(out, 'a', encoding='utf-8') as f:
            f.write(f"changed={'true' if changed else 'false'}\n")
    print(f'{len(activities)} sponsorship(s) this week, {len(fresh)} thanked')


if __name__ == '__main__':
    main()
