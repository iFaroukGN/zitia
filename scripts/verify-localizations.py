#!/usr/bin/env python3
"""Validate catalogs, compiler-extracted coverage, and optionally a built app.

Usage: python3 scripts/verify-localizations.py [--derived-data PATH] [--app PATH]
"""
import argparse
from collections import Counter
import json
from pathlib import Path
import plistlib
import re

ROOT = Path(__file__).resolve().parents[1]
LANGUAGES = {"en", "fr", "es", "pt-BR", "de", "it"}
FORMAT = re.compile(r"%(?:\d+\$)?(?:[-+0 #]*\d*(?:\.\d+)?)?(?:ll|l|h|z)?[@diufgs]")


def units(value):
    if "stringUnit" in value:
        yield value["stringUnit"]
    for branches in value.get("variations", {}).values():
        for branch in branches.values():
            yield from units(branch)


def placeholders(value):
    return Counter(re.sub(r"^%\d+\$", "%", p) for p in FORMAT.findall(value))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--derived-data", type=Path)
    parser.add_argument("--app", type=Path)
    args = parser.parse_args()
    catalogs = {}
    for path in ROOT.rglob("*.xcstrings"):
        catalog = json.loads(path.read_text())
        assert catalog["sourceLanguage"] == "en", path
        assert catalog["strings"], f"Empty catalog: {path}"
        catalogs.setdefault(path.stem, set()).update(catalog["strings"])
        for key, entry in catalog["strings"].items():
            assert set(entry["localizations"]) == LANGUAGES, (path, key, "missing language")
            for language, localized in entry["localizations"].items():
                if "stringSet" in localized:
                    phrases = localized["stringSet"]
                    assert phrases["state"] == "translated" and phrases["values"], (key, language)
                    assert all(p.count("${applicationName}") == 1 for p in phrases["values"]), (key, language)
                else:
                    translated = list(units(localized))
                    assert translated, (path, key, language)
                    source = list(units(entry["localizations"]["en"]))[0]["value"]
                    for unit in translated:
                        assert unit["state"] == "translated" and unit["value"], (key, language)
                        assert placeholders(unit["value"]) == placeholders(source), (key, language, "format mismatch")
                        assert unit["value"].count("**") % 2 == 0, (key, language, "unbalanced Markdown")

    # The examples shown in Quick actions must be phrases Siri actually registers.
    examples = json.loads((ROOT / "Localization/Localizable.xcstrings").read_text())["strings"]
    shortcuts = json.loads((ROOT / "ZiTiA/AppShortcuts.xcstrings").read_text())["strings"]
    for action in ("Collect this song in", "Play my last discovery in", "Stop the preview in"):
        example = examples[f"“Siri, {action.lower()} ZiTiA”"]["localizations"]
        phrases = shortcuts[action + " ${applicationName}"]["localizations"]
        for language in LANGUAGES:
            spoken = example[language]["stringUnit"]["value"].strip('“”„«» ')
            registered = phrases[language]["stringSet"]["values"]
            allowed = {"siri, " + phrase.replace("${applicationName}", "ZiTiA").casefold()
                       for phrase in registered}
            assert spoken.casefold() in allowed, (language, spoken, "unregistered Siri example")
    print("PASS: all three Siri examples match registered phrases in six languages")

    if args.derived_data:
        extracted = 0
        for path in (args.derived_data / "Build/Intermediates.noindex").rglob("*.stringsdata"):
            data = json.loads(path.read_text())
            for table, entries in data.get("tables", {}).items():
                for entry in entries:
                    assert entry["key"] in catalogs.get(table, set()), (path, table, entry["key"], "untranslated source")
                    extracted += 1
        assert extracted, "No compiler-extracted strings found"
        print(f"PASS: compiler-extracted strings covered ({extracted} entries across architectures/targets)")

    # Also check static literals in inactive feature flags and @unknown default branches,
    # which the compiler may omit from its extracted strings.
    literal = re.compile(
        r'(?:String\(localized:|(?:Text|Label|Button|Picker|Link|Section|TextField|SharePreview|ContentUnavailableView)\('
        r'|\.(?:navigationTitle|accessibilityLabel|accessibilityHint|alert|displayName|description)\()'
        r'\s*("(?:\\.|[^"\\])*")'
    )
    for folder in ("ZiTiA", "CollectionActivityExtension", "CollectionActivityShared"):
        for path in (ROOT / folder).glob("*.swift"):
            for match in literal.finditer(path.read_text()):
                if r"\(" not in match[1]:
                    key = json.loads(match[1])
                    if any(c.isalpha() for c in key):
                        assert key in catalogs["Localizable"], (path, key, "untranslated static literal")

    if args.app:
        for bundle in (args.app, args.app / "PlugIns/CollectionActivityExtension.appex"):
            assert bundle.is_dir(), bundle
            for language in LANGUAGES:
                localized = bundle / f"{language}.lproj"
                assert localized.is_dir(), localized
                for table in ("Localizable", "InfoPlist"):
                    values = plistlib.loads((localized / f"{table}.strings").read_bytes())
                    assert values, (bundle, language, table)
                plurals = plistlib.loads((localized / "Localizable.stringsdict").read_bytes())
                assert "%lld songs" in plurals, (bundle, language, "missing plural rules")
                if bundle == args.app:
                    assert (localized / "AppShortcuts.strings").is_file(), (language, "missing Siri phrases")
                    assert (localized / "nlu.appintents").is_dir(), (language, "missing Siri language model")
        print("PASS: all six languages compiled into app and widget, including permissions, plurals, and Siri resources")

    print(f"PASS: {sum(len(keys) for keys in catalogs.values())} catalog keys, six languages, format arguments, and Siri placeholders")


if __name__ == "__main__":
    main()
