#!/usr/bin/env python3
"""Generate the Belarusian Łacinka (`be-Latn`) strings from the Cyrillic (`be`) ones.

Specto ships Belarusian in both scripts. Translators edit only `be`; this script
writes every `be-Latn` entry in `Localizable.xcstrings` and `AppShortcuts.xcstrings`
by transliterating its `be` value, so the two can never say different things.
Regenerate the `.lproj` mirrors afterwards, as for any catalog change.

Usage:
    python3 Scripts/belarusian-lacinka.py          # rewrite be-Latn entries
    python3 Scripts/belarusian-lacinka.py --check  # exit 1 if any entry is stale

The transliteration follows classical Łacinka (ł/l, ć ś ź ń, č š ž, ch, ŭ) and
marks only the softness the official Cyrillic spelling writes; see ADR-0060.
"""

import json
import pathlib
import re
import sys

RESOURCES = pathlib.Path(__file__).resolve().parent.parent / "Sources/Specto/Resources"
CATALOGS = [RESOURCES / "Localizable.xcstrings", RESOURCES / "AppShortcuts.xcstrings"]
SOURCE, TARGET = "be", "be-Latn"

PLAIN = {
    "а": "a", "б": "b", "в": "v", "г": "h", "ґ": "g", "д": "d", "ж": "ž", "з": "z",
    "і": "i", "й": "j", "к": "k", "м": "m", "н": "n", "о": "o", "п": "p", "р": "r",
    "с": "s", "т": "t", "у": "u", "ў": "ŭ", "ф": "f", "х": "ch", "ц": "c", "ч": "č",
    "ш": "š", "ы": "y", "э": "e",
}
# Consonants that take an acute accent before a soft sign: зь сь нь ць (дзь → dź).
SOFTENED = {"з": "ź", "с": "ś", "н": "ń", "ц": "ć"}
# е ё ю я: "je" at the start of a syllable, "ie" after a consonant, "e" after л.
IOTATED = {"е": "e", "ё": "o", "ю": "u", "я": "a"}
VOWELS = set("аеёіоуыэюя")
APOSTROPHES = {"'", "’"}
# Unit symbols are international in the Latin script: "Гц" is "Hz", not "Hc".
LATIN_SYMBOLS = {"Гц": "Hz", "кГц": "kHz"}
SOFTENING = set("ьіеёюя")
# Assimilative softness, which official Cyrillic leaves unwritten but classical
# Łacinka marks: these consonants are soft before the listed soft consonants
# ("дз" is written "dz", so its "з" carries the accent). Velars never soften
# what precedes them, so "беларускі" stays "biełaruski".
LABIALS = set("вмпбф")
ASSIMILATES_BEFORE = {
    "с": LABIALS | set("сзцнл") | {"дз"},
    "з": LABIALS | set("сзцнл") | {"дз"},
    "дз": LABIALS | {"ц", "дз"},
    "ц": LABIALS | {"ц", "дз"},
    "н": {"н", "ц", "дз"},
}


def is_cyrillic_letter(char):
    return char.lower() in PLAIN or char.lower() in IOTATED or char.lower() in {"л", "ь"}


def apply_case(latin, source_char, word_is_upper):
    if not source_char.isupper():
        return latin
    return latin.upper() if word_is_upper else latin[:1].upper() + latin[1:]


def word_is_uppercase(text, index):
    """True when the Cyrillic word around `index` has two or more letters, all capitals."""
    start = index
    while start > 0 and is_cyrillic_letter(text[start - 1]):
        start -= 1
    end = index
    while end < len(text) and is_cyrillic_letter(text[end]):
        end += 1
    letters = [char for char in text[start:end] if char.isalpha()]
    return len(letters) > 1 and all(char.isupper() for char in letters)


def consonant_at(lowered, index):
    """The consonant starting at `index` ("дз" counts as one) and its length."""
    if lowered.startswith("дз", index):
        return "дз", 2
    return lowered[index : index + 1], 1


def is_soft(lowered, index):
    """True when the consonant starting at `index` is soft, written or assimilated."""
    consonant, length = consonant_at(lowered, index)
    after = index + length
    if after < len(lowered) and lowered[after] in SOFTENING:
        return True
    targets = ASSIMILATES_BEFORE.get(consonant)
    if not targets or after >= len(lowered):
        return False
    next_consonant, _ = consonant_at(lowered, after)
    return next_consonant in targets and is_soft(lowered, after)


def assimilated(lowered, index):
    """True when the consonant at `index` is soft only because of the next one."""
    consonant, length = consonant_at(lowered, index)
    after = index + length
    if consonant not in ASSIMILATES_BEFORE or after >= len(lowered) or lowered[after] in SOFTENING:
        return False
    next_consonant, _ = consonant_at(lowered, after)
    return next_consonant in ASSIMILATES_BEFORE[consonant] and is_soft(lowered, after)


def transliterate(text):
    # Words never affect each other, so unit symbols can be swapped whole.
    parts = re.split(r"([^\w'’]+)", text)
    return "".join(LATIN_SYMBOLS.get(part) or transliterate_run(part) for part in parts)


def transliterate_run(text):
    lowered = text.lower()
    out = []
    index = 0
    while index < len(text):
        char = text[index]
        lower = char.lower()
        following = text[index + 1].lower() if index + 1 < len(text) else ""
        previous = text[index - 1].lower() if index > 0 else ""
        upper_word = char.isupper() and word_is_uppercase(text, index)

        # The "з" of "дз" is where "дз" starts for softness purposes.
        start = index - 1 if lower == "з" and previous == "д" else index
        if lower in SOFTENED and following != "ь" and assimilated(lowered, start):
            out.append(apply_case(SOFTENED[lower], char, upper_word))
            index += 1
            continue

        if char in APOSTROPHES and is_cyrillic_letter(previous) and (following in IOTATED or following == "і"):
            # The apostrophe only marks a "j". е ё ю я write it themselves;
            # і doesn't, so it goes here ("сям'і" → "siamji").
            if following == "і":
                next_char = text[index + 1]
                out.append(apply_case("j", next_char, next_char.isupper() and word_is_uppercase(text, index + 1)))
            index += 1
            continue

        if lower == "л":
            if following == "ь":
                out.append(apply_case("l", char, upper_word))
                index += 2
                continue
            soft = following in IOTATED or following == "і"
            out.append(apply_case("l" if soft else "ł", char, upper_word))
        elif lower in IOTATED:
            vowel = IOTATED[lower]
            if previous == "л":
                latin = vowel
            elif previous in PLAIN and previous not in VOWELS and previous not in {"й", "ў"}:
                latin = "i" + vowel
            else:
                latin = "j" + vowel
            out.append(apply_case(latin, char, upper_word))
        elif lower in SOFTENED and following == "ь":
            out.append(apply_case(SOFTENED[lower], char, upper_word))
            index += 2
            continue
        elif lower == "ь":
            pass  # softness after other consonants has no Łacinka letter
        elif lower in PLAIN:
            out.append(apply_case(PLAIN[lower], char, upper_word))
        else:
            out.append(char)
        index += 1
    return "".join(out)


def convert_localization(localization):
    """Returns a copy of a `be` localization with every string transliterated."""
    converted = json.loads(json.dumps(localization))
    if "stringUnit" in converted:
        converted["stringUnit"]["value"] = transliterate(converted["stringUnit"]["value"])
    if "stringSet" in converted:
        converted["stringSet"]["values"] = [transliterate(value) for value in converted["stringSet"]["values"]]
    if "variations" in converted:
        for cases in converted["variations"].values():
            for case, nested in cases.items():
                cases[case] = convert_localization(nested)
    # Strings with several plural arguments keep their forms per argument.
    for argument, substitution in converted.get("substitutions", {}).items():
        converted["substitutions"][argument] = convert_localization(substitution)
    return converted


def regenerate(catalog_path, check):
    original = catalog_path.read_text(encoding="utf-8")
    catalog = json.loads(original)
    stale = []
    for key, entry in catalog.get("strings", {}).items():
        localizations = entry.get("localizations", {})
        if SOURCE not in localizations:
            if TARGET in localizations:
                stale.append(key)
                del localizations[TARGET]
            continue
        expected = convert_localization(localizations[SOURCE])
        if localizations.get(TARGET) != expected:
            stale.append(key)
            localizations[TARGET] = expected
        # Keep the catalog's alphabetical locale order, as Xcode writes it.
        entry["localizations"] = dict(sorted(localizations.items()))

    if check:
        for key in stale:
            print(f"{catalog_path.name}: {TARGET} is stale for {key!r}", file=sys.stderr)
        return not stale

    if stale:
        updated = json.dumps(catalog, ensure_ascii=False, indent=2) + "\n"
        catalog_path.write_text(updated, encoding="utf-8")
        print(f"{catalog_path.name}: updated {len(stale)} {TARGET} entries")
    return True


def main():
    check = "--check" in sys.argv[1:]
    results = [regenerate(path, check) for path in CATALOGS]
    if check and not all(results):
        print("Run python3 Scripts/belarusian-lacinka.py to regenerate them.", file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
