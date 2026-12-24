#!/usr/bin/env bash
# Localization gate for ComiNavi.
#
# English is the source language and Japanese is a translation. This script
# fails when:
#   - the project's developmentRegion is not `en`, or `en` is missing from knownRegions;
#   - a string catalog does not use `en` as its source language, or has no `en` units;
#   - a catalog key contains CJK text (keys must be English source strings);
#   - a translatable entry lacks a translated ja, ko, zh-Hans, or zh-Hant value;
#   - a translation uses different format placeholders than its key;
#   - a Swift string literal in the app target (not tests or fixtures) contains CJK text;
#   - a Chinese (zh-Hans or zh-Hant) value breaks the Chinese style rules: it
#     ends with a full stop (。), uses a banned term, drops or translates a
#     protected name that its English source contains, or gives a fixed term
#     another translation;
#   - a localized InfoPlist.strings is missing, lacks a key that the English
#     one has, or has an empty value, or the English permission copy differs
#     from Info.plist;
#   - a value whose English source ends with "Please try again." does not
#     contain that language's "Please try again." word for word;
#   - a value writes an ellipsis as three full stops (...) instead of the
#     ellipsis character (…), so one screen never mixes the two;
#   - a value has two "~": Text reads the part between them as Markdown and
#     strikes it through.
#
# Legitimate exceptions (Japanese data that the app parses or matches, such as
# hall names and space codes) go in scripts/xcstrings-allowlist.txt, or on a
# single line with a trailing `// l10n-allow-cjk` comment.
#
# Usage: scripts/check-xcstrings.sh [repo-root]

set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="${1:-$(cd "$script_dir/.." && pwd)}"

exec python3 -I - "$root" "$script_dir/xcstrings-allowlist.txt" <<'PY'
import glob
import json
import os
import re
import sys

root, allowlist_path = sys.argv[1], sys.argv[2]
cjk = re.compile(r"[぀-ヿ㐀-䶿一-鿿가-힯＀-￯]")
placeholder = re.compile(r"%(?:(\d+)\$)?[-+ #0]*\d*(?:\.\d+)?(lld|ld|lu|llu|d|i|u|f|@|s|c|x|X|e|g)")
literal = re.compile(r'"(?:[^"\\\n]|\\.)*"')
languages = ["ja", "ko", "zh-Hans", "zh-Hant"]

allowed_files, allowed_keys = set(), set()
if os.path.exists(allowlist_path):
    for raw in open(allowlist_path, encoding="utf-8"):
        line = raw.split("  #", 1)[0].strip()
        if not line or line.startswith("#"):
            continue
        kind, _, value = line.partition(":")
        if kind == "file":
            allowed_files.add(value.strip())
        elif kind == "key":
            allowed_keys.add(value.strip())

errors = []

def placeholders(text):
    # Positional specifiers (%2$@) may reorder arguments, so compare the sorted types.
    return sorted(kind for _, kind in placeholder.findall(text))

def values(localization):
    if "stringUnit" in localization:
        unit = localization["stringUnit"]
        return [(unit.get("state"), unit.get("value", ""))]
    found = []
    for variation in localization.get("variations", {}).values():
        for case in variation.values():
            found.extend(values(case))
    return found

project = open(os.path.join(root, "ComiNavi.xcodeproj/project.pbxproj"), encoding="utf-8").read()
if "developmentRegion = en;" not in project:
    errors.append("project.pbxproj: developmentRegion must be en")
regions = re.search(r"knownRegions = \(([^)]*)\)", project)
if not regions or not re.search(r"(?m)^\s*en,\s*$", regions.group(1)):
    errors.append("project.pbxproj: knownRegions must contain en")

for path in sorted(glob.glob(os.path.join(root, "ComiNavi", "**", "*.xcstrings"), recursive=True)):
    name = os.path.relpath(path, root)
    catalog = json.load(open(path, encoding="utf-8"))
    if catalog.get("sourceLanguage") != "en":
        errors.append(f"{name}: sourceLanguage must be en")
    strings = catalog.get("strings", {})
    if strings and not any("en" in entry.get("localizations", {}) for entry in strings.values()):
        errors.append(f"{name}: table has no en units")
    for key, entry in strings.items():
        if cjk.search(key) and key not in allowed_keys:
            errors.append(f"{name}: key contains CJK text: {key!r}")
        if entry.get("shouldTranslate") is False:
            continue
        localizations = entry.get("localizations", {})
        for language in languages:
            found = values(localizations.get(language, {}))
            if not found or any(state != "translated" or not value for state, value in found):
                errors.append(f"{name}: {language} translation missing or not reviewed: {key!r}")
                continue
            expected = placeholders(key)
            for _, value in found:
                if placeholders(value) != expected:
                    errors.append(f"{name}: {language} placeholders differ from key: {key!r}")
                    break

for path in sorted(glob.glob(os.path.join(root, "ComiNavi", "**", "*.swift"), recursive=True)):
    name = os.path.relpath(path, root)
    if name in allowed_files or "/Fixtures/" in name:
        continue
    for number, line in enumerate(open(path, encoding="utf-8"), 1):
        stripped = line.strip()
        if stripped.startswith("//") or "l10n-allow-cjk" in line:
            continue
        for match in literal.finditer(line):
            if cjk.search(match.group()) and match.group()[1:-1] not in allowed_keys:
                errors.append(f"{name}:{number}: Swift literal contains CJK text: {match.group()}")

# Chinese style rules. A value never ends with a full stop, never uses a
# banned term, keeps every protected name that its English source contains,
# and uses the fixed translation of a fixed term.
chinese = ["zh-Hans", "zh-Hant"]
banned_terms = ["先生", "老板", "老闆", "业主", "業主", "擁有者", "课文", "課文"]
protected_names = [
    "Tokyo Big Sight", "Comic Market", "Comiket", "Comike Web Catalog", "Cosplay",
    "FamilyMart", "Lawson", "7-Eleven", "Daily Yamazaki", "Ministop", "Seven Bank",
    "pixiv", "Google",
]
fixed_terms = {
    "ATM available": ("有ATM", "有ATM"),
    "AM Entry": ("上午入场", "上午入場"),
    "Beginner guide in Simplified Chinese": ("简体中文新手指南", "簡體中文初學者指南"),
    "PM Entry": ("下午入场", "下午入場"),
    "Empty text": ("空文本", "空文本"),
    "Event day": ("举办日", "舉辦日期"),
    "Galleria": ("连廊", "連廊"),
    "Import": ("导入", "匯入"),
    "Official beginner guide": ("官方新手指南", "官方初學者指南"),
    "Owner": ("所有者", "所有者"),
    "Profile": ("我", "我"),
    "Match all": ("匹配全部", "匹配全部"),
    "Match any": ("匹配任一项", "匹配任一項"),
    "Match tags": ("匹配标签", "匹配標籤"),
    "Possible match": ("可能匹配", "可能匹配"),
    "Tag matching": ("标签匹配", "標籤匹配"),
    "Unmatched": ("未匹配", "未匹配"),
}

def chinese_style(where, source, language, value):
    if value.endswith("。"):
        errors.append(f"{where}: {language} value ends with a full stop (。): {source!r}")
    for term in banned_terms:
        if term in value:
            errors.append(f"{where}: {language} value uses the banned term {term}: {source!r}")
    for name in protected_names:
        if name.lower() in source.lower() and name not in value:
            errors.append(f"{where}: {language} value must keep the name {name!r} as written: {source!r}")

for path in sorted(glob.glob(os.path.join(root, "ComiNavi", "**", "*.xcstrings"), recursive=True)):
    name = os.path.relpath(path, root)
    strings = json.load(open(path, encoding="utf-8")).get("strings", {})
    for key, entry in strings.items():
        localizations = entry.get("localizations", {})
        for language in chinese:
            for _, value in values(localizations.get(language, {})):
                chinese_style(name, key, language, value)
            expected = fixed_terms.get(key)
            if expected is None or not localizations.get(language):
                continue
            want = expected[chinese.index(language)]
            for _, value in values(localizations[language]):
                if value != want:
                    errors.append(f"{name}: {language} value of the fixed term {key!r} must be {want!r}, not {value!r}")

# Retry advice. The catalog error shows "Please try again." under its reason
# unless the reason already says it (CatalogErrorSurface.showsAdvice), so a
# reason that ends with the advice repeats that language's advice word for word.
advice_key = "Please try again."
for path in sorted(glob.glob(os.path.join(root, "ComiNavi", "**", "*.xcstrings"), recursive=True)):
    name = os.path.relpath(path, root)
    strings = json.load(open(path, encoding="utf-8")).get("strings", {})
    if advice_key not in strings:
        continue
    advice = strings[advice_key].get("localizations", {})
    for key, entry in strings.items():
        if key == advice_key or not key.endswith(advice_key):
            continue
        localizations = entry.get("localizations", {})
        for language in languages:
            wanted = [value for _, value in values(advice.get(language, {}))]
            for _, value in values(localizations.get(language, {})):
                if wanted and wanted[0] not in value:
                    errors.append(f"{name}: {language} value must contain the {language} {advice_key!r} ({wanted[0]!r}) word for word: {key!r}")

# The ellipsis. Every language writes "…", the character the English source
# uses; "..." next to it on one screen looks like a different style.
for path in sorted(glob.glob(os.path.join(root, "ComiNavi", "**", "*.xcstrings"), recursive=True)):
    name = os.path.relpath(path, root)
    strings = json.load(open(path, encoding="utf-8")).get("strings", {})
    for key, entry in strings.items():
        if "..." in key:
            errors.append(f"{name}: key writes an ellipsis as three full stops (...), not …: {key!r}")
        localizations = entry.get("localizations", {})
        for language in ["en"] + languages:
            for _, value in values(localizations.get(language, {})):
                if "..." in value:
                    errors.append(f"{name}: {language} value writes an ellipsis as three full stops (...), not …: {key!r}")

# Ranges. Text renders a catalog value as Markdown, and Markdown strikes
# through what stands between two "~": "동 4~6홀 … 동 1~3홀" showed "동 46홀 …
# 동 13홀" with a line through it. A range takes "–" instead.
for path in sorted(glob.glob(os.path.join(root, "ComiNavi", "**", "*.xcstrings"), recursive=True)):
    name = os.path.relpath(path, root)
    strings = json.load(open(path, encoding="utf-8")).get("strings", {})
    for key, entry in strings.items():
        localizations = entry.get("localizations", {})
        for language in ["en"] + languages:
            for _, value in values(localizations.get(language, {})):
                if value.count("~") > 1:
                    errors.append(f"{name}: {language} value has two \"~\", which Text strikes through; write a range with –: {key!r}")

# InfoPlist.strings. Every language has one with every key of the English
# file, and the English permission copy matches Info.plist.
import plistlib

strings_line = re.compile(r'^\s*"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)"\s*;\s*$')

def read_strings(path):
    entries = {}
    for line in open(path, encoding="utf-8"):
        match = strings_line.match(line)
        if match:
            entries[match.group(1)] = match.group(2)
    return entries

info_plist = plistlib.load(open(os.path.join(root, "ComiNavi", "Info.plist"), "rb"))
english_path = os.path.join(root, "ComiNavi", "en.lproj", "InfoPlist.strings")
if not os.path.exists(english_path):
    errors.append("ComiNavi/en.lproj/InfoPlist.strings: missing")
    english = {}
else:
    english = read_strings(english_path)
for key, value in info_plist.items():
    if key.endswith("UsageDescription"):
        if key not in english:
            errors.append(f"ComiNavi/en.lproj/InfoPlist.strings: missing {key}, which Info.plist has")
        elif english[key] != value:
            errors.append(f"ComiNavi/en.lproj/InfoPlist.strings: {key} differs from Info.plist")
for language in languages:
    name = f"ComiNavi/{language}.lproj/InfoPlist.strings"
    path = os.path.join(root, name)
    if not os.path.exists(path):
        errors.append(f"{name}: missing")
        continue
    localized = read_strings(path)
    for key, source in english.items():
        value = localized.get(key, "")
        if not value:
            errors.append(f"{name}: {key} is missing or empty")
        elif language in chinese:
            chinese_style(name, source, language, value)

if errors:
    print("\n".join(errors))
    print(f"\ncheck-xcstrings: {len(errors)} problem(s)", file=sys.stderr)
    sys.exit(1)
print("check-xcstrings: OK")
PY
