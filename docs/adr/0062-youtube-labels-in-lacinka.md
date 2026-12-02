# ADR-0062: YouTube's labels in Łacinka

## Status

Accepted.

## Context

Specto's Łacinka language (`be-Latn`, ADR-0060) asks YouTube and YouTube Music for Belarusian
(`hl=be`): both reject `hl=be-Latn`. The app's own strings are in Łacinka, but everything YouTube
writes came back in Cyrillic: view counts ("1,2 тыс. праглядаў"), upload dates ("3 дні таму"),
subscriber counts, badges, chips, search filters, shelf titles, and the kind and play count in a
song's subtitle ("Песня • … • 2,5 млрд прайграванняў").

Read-only guest probes with `api-explorer --hl be` (2026-12-01: YouTube home, search, watch next,
a channel; YouTube Music home, explore, search) showed two more things:

- YouTube Music sends Russian content to Belarusian listeners: shelf titles such as "Все хиты" and
  playlist names such as "Золотые поп-хиты". It isn't Belarusian, and Łacinka spelling would garble
  it.
- Belarusian and Czech item-kind words ("Песня", "Выканаўца", "Skladba", …) were missing from the
  parsers' lists of localized kind words. A song's kind was shown as its artist.

## Decision

- `BelarusianLacinka` ports `Scripts/belarusian-lacinka.py` to Swift. A test checks it against
  every `be` → `be-Latn` pair in the catalog, so the two can't drift.
- `YouTubeLacinkaRewriter` rewrites a decoded response before the parsers read it, only while the
  app shows Łacinka. It runs at the JSON decode points of `YouTubeClient`, `YTMusicClient` and
  `YouTubeFeedParser.parseHomeBundle`. A language change already clears the API cache, so a cached
  response never crosses from one script to the other.
- What it rewrites:
  - **Label keys**: every string. These are keys whose value is wholly YouTube's (`viewCountText`,
    `publishedTimeText`, `subscriberCountText`, `voteCount`, …), and keys that are YouTube's only
    inside one renderer (a shelf's `title`, a chip's `text`, a badge's `label`).
  - **Mixed keys**: only the parts that are YouTube's. These are keys where YouTube's words sit
    beside names (`subtitle`, `flexColumns`, `metadataRows`). A part qualifies when it starts with
    a count or every word in it is in a label vocabulary. A run with a link is a name and stays.
    Strings joined with "•" are split first.
  - Nothing else. Titles, names, descriptions and comments stay as written. So does any string with
    letters Belarusian doesn't have (и щ ъ ї є).
- The parsers' kind and count words gain Belarusian (both scripts) and Czech.

## Consequences

- A YouTube label outside these keys stays in Cyrillic until its key is added. The probes cover the
  screens Specto shows, not every renderer YouTube has.
- A name made only of label words ("Новы год" as a song title in a song row) could change. Mixed
  text never rewrites links, so this needs a name without a link.
- Belarusian content in titles stays Cyrillic. Telling Belarusian from Russian reliably needs more
  than letters.
