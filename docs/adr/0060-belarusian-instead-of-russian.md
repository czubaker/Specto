# ADR-0060: Belarusian in two scripts instead of Russian

## Status

Accepted.

## Context

Specto inherited eighteen UI languages from Kaset, Russian among them. Settings → General →
Language → Content Language sets three things at once (`SettingsManager.ContentLanguage`):

- the `.lproj` bundle the UI reads (`AppLocalization.setLanguage`);
- the SwiftUI `locale` for the window scenes;
- the `hl` parameter that `YTMusicClient` and `YouTubeClient` send, which decides the language of
  YouTube's own strings: shelf titles, view counts, menus.

The maintainer wants Specto to have no Russian at all, with no way to switch the app to it, and to
offer Belarusian instead, in both of its alphabets: Cyrillic and Łacinka (the Latin alphabet).

Read-only guest probes with `api-explorer --hl` (2026-11-30, `browse FEmusic_explore` on YouTube
Music and `--youtube browse FEwhat_to_watch`) showed:

- `hl=be` returns Belarusian on both services ("Новыя альбомы і сінглы", "Галоўная старонка").
- `hl=be-Latn` is rejected by both with HTTP 400 `INVALID_ARGUMENT`, like a made-up code. YouTube
  has no Łacinka.

Foundation has no formatting data for `be-Latn` either: dates and relative times fall back to
English ("3 days ago"), while `be` formats them in Cyrillic. The app formats almost nothing with
the scene locale; the catalog has no plural variants.

## Decision

### Languages

- Remove Russian: the `russian` case, `ru.lproj`, its `Package.swift` entry, and the `ru` entries in
  `Localizable.xcstrings` and `AppShortcuts.xcstrings`. `Scripts/build-app.sh` also deletes
  Sparkle's `ru.lproj` from the packaged framework, so no Russian ships in the bundle.
- The Chrome extension (ADR-0059) ships no `ru` locale either, and gains `cs`. It has no `be`:
  Chrome has no Belarusian UI, so the Belarusian setup steps quote Chrome's English labels.
- Add `belarusian` (`be`, "Беларуская") and `belarusianLatin` (`be-Latn`, "Biełaruskaja
  (łacinka)"). `be-Latn` is the identifier Apple and CLDR use for Belarusian in the Latin script;
  like `zh-Hans`, it names a script, not a region. Both are fully translated, App Shortcut phrases
  included.
- Łacinka changes only Specto's own UI. It sends `hl=be`, so YouTube's strings come in Cyrillic
  Belarusian: the closest language YouTube has, and the only safe value, since `be-Latn` would
  fail every request. Its scene locale stays `be-Latn`, the honest identifier, at the cost of
  English date formatting in the few places that use the locale.

### Nothing resolves to Russian

- A saved `russian` selection no longer decodes. `ContentLanguage.stored(rawValue:)` maps any
  unknown value to System Default, and `SettingsManager` removes a stale `russian` value from
  UserDefaults. Other unknown values stay, since a newer build may have written them.
- System Default never shows Russian UI: there is no `ru` bundle, so macOS's bundle lookup takes
  the next preferred language that Specto ships, or English.
- System Default never asks YouTube for Russian either. When the system language is Russian,
  `apiLanguageCode(for:preferredLanguages:)` takes the next preferred language that Specto
  ships, as the UI does, or English. Other system languages are sent as before.
- System Default never formats in Russian: with a Russian system language, the scene locale
  (`ContentLanguage.systemLocale`) takes that same language and keeps the system region.

### Łacinka is generated, not translated

Translators edit only `be`. `Scripts/belarusian-lacinka.py` writes every `be-Latn` entry in both
catalogs by transliterating its `be` value, and `--check` reports stale entries. The `.lproj`
mirrors are regenerated afterwards, as for any catalog change.

The transliteration is classical Łacinka: `ł` for hard and `l` for soft л, `ć ś ź ń dź` for soft
consonants, `č š ž ch ŭ`, and `je ie e` (`ja ia a`, …) for е ё ю я at the start of a syllable,
after a consonant, and after л. Classical Łacinka also writes assimilative softness, which the
official Cyrillic spelling leaves unwritten: с з ц дз н before a soft consonant ("змесціва" →
"źmieściva", "песні" → "pieśni"), never before velars ("беларускі" → "biełaruski"). The other
Latin scheme, the 2007 official romanization of place names (`ĺ`, no `ł`), was not chosen: it is
meant for maps, not for reading.

## Consequences

- Belarusian Cyrillic follows the official 2008
  orthography and YouTube's own Belarusian vocabulary ("плэй-ліст", "абагуліць", "упадабаныя").
- A Łacinka user sees Cyrillic in YouTube's content (shelf titles, view counts) next to a Latin UI.
  Transliterating YouTube's strings on the client could close that gap later.
- `be-Latn` has no Siri support; its App Shortcut phrases exist because `build-app.sh` requires
  phrases for every shipped `.lproj`.
- Russian audio tracks and captions that YouTube offers for a video stay selectable: they are video
  content, not Specto's language.
- `AppLocalizationTests.russianIsNotShipped` fails if a Russian case, bundle, or catalog entry comes
  back.
