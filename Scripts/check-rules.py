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
import json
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
    try:
        until = datetime.date.fromisoformat(fields.group("date"))
    except ValueError:
        report(path, number, rule, f"the exception's date {fields.group('date')} is not a real date")
        return True
    if until < TODAY:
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


# --- test-plans --------------------------------------------------------------
#
# Test plans name tests by string. A renamed test silently leaves its plan,
# and the Unit and Perf plans must split the unit tests between them.

CLASS_DECL = re.compile(r"^(?:@\w+\s+)*(?:final\s+)?(?:class|extension)\s+(\w+)")
TEST_FUNC = re.compile(r"^    (?:@\w+\s+)*(?:override\s+)?func\s+(test\w*)\s*\(")
ELAPSED = re.compile(
    r"ContinuousClock|SuspendingClock|CFAbsoluteTimeGetCurrent|DispatchTime\.now|"
    r"\.duration\(to:|timeIntervalSince\(|\belapsed\b|clock\.now\s*-"
)
UPPER_BOUND = re.compile(r"XCTAssertLessThan(?:OrEqual)?\(")
XCTEST_METRICS = re.compile(r"\bmeasure\s*(?:\(|\{)")


def read_tests(target):
    """A target's test methods, `Class/method()` to (path, line, body), and its class names."""
    tests, classes = {}, set()
    for path in sorted((ROOT / target).rglob("*.swift")):
        lines = path.read_text(encoding="utf-8").splitlines()
        owner = None
        for index, line in enumerate(lines):
            if match := CLASS_DECL.match(line):
                owner = match.group(1)
                classes.add(owner)
                continue
            if owner and (match := TEST_FUNC.match(line)):
                body = []
                for following in range(index + 1, len(lines)):
                    body.append((following + 1, lines[following]))
                    if lines[following] == "    }":
                        break
                tests[f"{owner}/{match.group(1)}()"] = (path, index + 1, body)
    return tests, classes


def plan_entries(name):
    path = ROOT / "TestPlans" / f"{name}.xctestplan"
    plan = json.loads(path.read_text(encoding="utf-8"))
    entries = {}
    for target in plan.get("testTargets", []):
        target_name = target["target"]["name"]
        for key in ("selectedTests", "skippedTests"):
            for entry in target.get(key, []):
                entries.setdefault(target_name, {}).setdefault(key, []).append(entry)
    return path, entries


def covers(entries, test):
    owner = test.split("/", 1)[0]
    return test in entries or owner in entries


def check_test_plans():
    rule = "test-plans"
    targets = {name: read_tests(name) for name in ("ComiNaviTests", "ComiNaviUITests")}

    plans = {}
    for path in sorted((ROOT / "TestPlans").glob("*.xctestplan")):
        plan_path, entries = plan_entries(path.stem)
        plans[path.stem] = entries
        for target_name, keyed in entries.items():
            tests, classes = targets.get(target_name, ({}, set()))
            for key, names in keyed.items():
                for name in names:
                    if name not in tests and name not in classes:
                        report(
                            plan_path, 1, rule,
                            f"{key} names {target_name}/{name}, which does not exist. "
                            "Rename the entry with the test, or remove it",
                        )

    unit = plans.get("Unit", {}).get("ComiNaviTests", {})
    perf = plans.get("Perf", {}).get("ComiNaviTests", {})
    unit_skipped = set(unit.get("skippedTests", []))
    perf_selected = set(perf.get("selectedTests", []))
    for name in sorted(perf_selected - unit_skipped):
        report(ROOT / "TestPlans/Unit.xctestplan", 1, rule,
               f"Perf runs {name}, so Unit must skip it: add it to skippedTests")
    for name in sorted(unit_skipped - perf_selected):
        report(ROOT / "TestPlans/Perf.xctestplan", 1, rule,
               f"Unit skips {name}, so Perf must run it: add it to selectedTests")

    # A wall-clock budget fails on a busy Mac, so it runs only in Perf.
    tests, _ = targets["ComiNaviTests"]
    for test, (path, line, body) in sorted(tests.items()):
        if covers(perf_selected, test):
            continue
        text = "\n".join(code_part(source) for _, source in body)
        if XCTEST_METRICS.search(text) or (UPPER_BOUND.search(text) and ELAPSED.search(text)):
            flagged = next(
                (number for number, source in body
                 if UPPER_BOUND.search(code_part(source)) or XCTEST_METRICS.search(code_part(source))),
                line,
            )
            source = dict(body).get(flagged, "")
            if allowed(path, flagged, source, rule):
                continue
            report(
                path, flagged, rule,
                f"{test} asserts elapsed time. Add it to selectedTests in TestPlans/Perf.xctestplan "
                "and to skippedTests in TestPlans/Unit.xctestplan, and keep a correctness test in Unit",
            )

    # UISmoke runs every UI test except the ones it skips, so a new UI test
    # runs there by default. A list of selected tests leaves new tests out.
    smoke = plans.get("UISmoke", {}).get("ComiNaviUITests", {})
    if smoke.get("selectedTests"):
        report(ROOT / "TestPlans/UISmoke.xctestplan", 1, rule,
               "UISmoke must not list selectedTests. It runs every UI test; "
               "add a test that needs an account, a network, or more than 60 s to skippedTests")


check_ui_test_launch()
check_test_plans()

if errors:
    print("\n".join(errors), file=sys.stderr)
    print(f"\ncheck-rules: {len(errors)} problem(s)", file=sys.stderr)
    sys.exit(1)
print("check-rules: OK")
