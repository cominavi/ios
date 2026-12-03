#!/usr/bin/env python3
"""Repository rules that a build does not enforce. `Scripts/check` runs them.

Usage: python3 -I Scripts/check-rules.py [repo-root]

Each rule prints `path:line: rule: problem. What to do instead.` and the script
exits 1 when any rule fails.

An exception goes on the offending line, with a reason, an expiry date, and
the person who approved it:

    // check-allow <rule>: <reason>; until YYYY-MM-DD; approved-by <name>

An expired or incomplete exception is itself an error.
"""

import datetime
import re
import sys
from pathlib import Path

ROOT = Path(sys.argv[1] if len(sys.argv) > 1 else Path(__file__).resolve().parent.parent)
TODAY = datetime.date.today()
ALLOW = re.compile(r"//\s*check-allow\s+(?P<rule>[\w-]+):(?P<rest>.*)$")
ALLOW_FIELDS = re.compile(
    r"^\s*(?P<reason>[^;]*\S)\s*;\s*until\s+(?P<date>\d{4}-\d{2}-\d{2})\s*;\s*approved-by\s+(?P<who>\S.*?)\s*$"
)

errors = []


def report(path, line, rule, message):
    errors.append(f"{path.relative_to(ROOT)}:{line}: {rule}: {message}")


def allowed(path, number, line, rule):
    """True when the line carries a valid exception for `rule`."""
    match = ALLOW.search(line)
    if not match or match.group("rule") != rule:
        return False
    fields = ALLOW_FIELDS.match(match.group("rest"))
    if not fields:
        report(path, number, rule, "the exception needs `<reason>; until YYYY-MM-DD; approved-by <name>`")
        return True
    if datetime.date.fromisoformat(fields.group("date")) < TODAY:
        report(path, number, rule, f"the exception expired on {fields.group('date')}. Fix the line or renew the exception")
    return True


def code_part(line):
    """The line without a trailing `//` comment; string contents become blanks."""
    out, in_string, escaped = [], False, False
    for i, char in enumerate(line):
        if in_string:
            if escaped:
                escaped = False
            elif char == "\\":
                escaped = True
            elif char == '"':
                in_string = False
                out.append(char)
                continue
            out.append(" ")
            continue
        if char == '"':
            in_string = True
            out.append(char)
            continue
        if line.startswith("//", i):
            break
        out.append(char)
    return "".join(out)


def string_literals(line):
    """The string literals on a line, outside any trailing comment."""
    code = code_part(line)
    return [line[m.start() + 1 : m.end() - 1] for m in re.finditer(r'"[^"]*"', code)]


# --- ui-test-launch ----------------------------------------------------------
#
# Every UI test builds its app with XCUIApplication.cominavi(...), which pins
# the language, the region, and the first tab. A test that builds the app
# itself inherits whatever the simulator or an earlier test left behind.

LAUNCH_FACTORY = ROOT / "ComiNaviUITests/XCUIApplication+Launch.swift"
LAUNCH_HINT = "use XCUIApplication.cominavi(...) from ComiNaviUITests/XCUIApplication+Launch.swift"
PINNED_ARGUMENTS = {
    "-AppleLanguages": "pass `language:` to XCUIApplication.cominavi(...)",
    "-AppleLocale": "pass `language:` to XCUIApplication.cominavi(...)",
    "-cominavi-ui-testing-initial-tab": "pass `initialTab:` to XCUIApplication.cominavi(...)",
}


def check_ui_test_launch():
    rule = "ui-test-launch"
    for path in sorted((ROOT / "ComiNaviUITests").rglob("*.swift")):
        if path == LAUNCH_FACTORY:
            continue
        for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
            code = code_part(line)
            problems = []
            if "XCUIApplication()" in code:
                problems.append(
                    f"`XCUIApplication()` starts the app in the simulator's language and last tab; {LAUNCH_HINT}"
                )
            if re.search(r"\.launchArguments\s*=(?!=)", code):
                problems.append(
                    "assigning `launchArguments` drops the pinned language and tab; "
                    "pass the arguments to XCUIApplication.cominavi(...) or append with `+=`"
                )
            for literal in string_literals(line):
                if literal in PINNED_ARGUMENTS:
                    problems.append(f"`{literal}` is set by the launch factory; {PINNED_ARGUMENTS[literal]}")
            if problems and not allowed(path, number, line, rule):
                for problem in problems:
                    report(path, number, rule, problem)


check_ui_test_launch()

if errors:
    print("\n".join(errors), file=sys.stderr)
    print(f"\ncheck-rules: {len(errors)} problem(s)", file=sys.stderr)
    sys.exit(1)
print("check-rules: OK")
