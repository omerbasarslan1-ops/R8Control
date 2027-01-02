#!/usr/bin/env python3
"""Generate one focused, iOS 12-safe R8Control improvement using GEMINI_API_KEY."""
import json
import os
import sys
import urllib.request

TASKS = [
    ("Sources/DebugConsole.swift", "Improve log readability by adding severity prefix tags and keeping iOS 12 compatibility."),
    ("Sources/Theme.swift", "Refine R8Theme semantic helper methods for pill badges, hairline dividers, and consistent spacing."),
    ("Sources/SettingsViewController.swift", "Add subtle footer counts and clearer locked-row contrast without changing existing public signatures."),
    ("Sources/PresetsViewController.swift", "Polish empty-state message and cell spacing using R8Theme tokens."),
    ("Sources/CardBrowserViewController.swift", "Improve empty/error state clarity and thumbnail border styling using R8Theme tokens."),
    ("Sources/HapticDial.swift", "Refine haptic dial tick contrast and value label legibility using R8Theme tokens."),
    ("Sources/Views.swift", "Refine ActionButton and AudioVUMeterView visual consistency using R8Theme tokens."),
    ("Sources/DebugConsole.swift", "Add a copy-errors-only helper action without breaking existing buttons or layout."),
    ("Sources/SettingsViewController.swift", "Add a subtle pinned-star indicator prefix on Quick Access rows."),
    ("Sources/PresetsViewController.swift", "Add concise category badges using R8Theme.amberSoft."),
    ("Sources/CardBrowserViewController.swift", "Ensure accessibility labels are clear on filter, refresh, and close controls."),
    ("Sources/Theme.swift", "Document all R8Theme color and typography tokens concisely."),
]

def main():
    key = os.environ.get("GEMINI_API_KEY", "").strip()
    if not key:
        print("GEMINI_API_KEY secret is not set; skipping.")
        return 0

    idx = int(os.environ.get("RUN_INDEX", "0"))
    if idx < 0 or idx >= len(TASKS):
        print(f"RUN_INDEX {idx} out of range; skipping.")
        return 0

    path, goal = TASKS[idx]
    if not os.path.exists(path):
        print(f"Target file {path} not found; skipping.")
        return 0

    with open(path, "r", encoding="utf-8") as f:
        src = f.read()

    prompt = (
        f"You are updating a single Swift 5.0 file (iOS 12 deployment target) in R8Control.\n"
        f"File: {path}\n"
        f"Goal: {goal}\n"
        f"Rules: Keep all public/internal APIs intact, guard iOS 13+ APIs with #available(iOS 13.0, *), "
        f"do not invent Canon PTP hex codes, return ONLY the complete updated Swift file text with no markdown fences.\n\n"
        f"Current file:\n{src}"
    )

    url = f"https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent?key={key}"
    payload = json.dumps({
        "contents": [{"parts": [{"text": prompt}]}],
        "generationConfig": {"temperature": 0.2},
    }).encode("utf-8")

    req = urllib.request.Request(url, data=payload, headers={"Content-Type": "application/json"}, method="POST")
    with urllib.request.urlopen(req, timeout=90) as resp:
        data = json.loads(resp.read().decode("utf-8"))

    text = data["candidates"][0]["content"]["parts"][0]["text"]
    if text.startswith("```"):
        lines = text.splitlines()
        if lines and lines[0].startswith("```"):
            lines = lines[1:]
        if lines and lines[-1].startswith("```"):
            lines = lines[:-1]
        text = "\n".join(lines) + "\n"

    if text.count("{") != text.count("}") or text.count("(") != text.count(")"):
        print("Generated Swift failed brace/paren balance check; skipping.")
        return 0

    if text.strip() == src.strip():
        print("No meaningful change generated.")
        return 0

    with open(path, "w", encoding="utf-8") as f:
        f.write(text)
    print(f"Updated {path} for task {idx + 1}/12.")
    return 0

if __name__ == "__main__":
    sys.exit(main())
