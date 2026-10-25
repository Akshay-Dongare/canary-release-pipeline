#!/usr/bin/env bash
# Posts a release's outcome to the Discord webhook in DISCORD_WEBHOOK_URL: a canary promoted or
# rolled back, or a release whose staging checks failed.
set -euo pipefail

outcome=${OUTCOME:-}
if [[ $outcome != promoted && $outcome != rolled-back && $outcome != staging-failed ]]; then
  echo "::error::OUTCOME '$outcome' must be promoted, rolled-back, or staging-failed." >&2
  exit 1
fi

payload="$(python3 -c 'import json, os, pathlib
outcome, decision = os.environ["OUTCOME"], os.environ.get("DECISION", "")
target = os.environ.get("TARGET", "unknown VM")
report_file = pathlib.Path(os.environ.get("REPORT_FILE") or "/nonexistent")
report = report_file.read_text().strip() if report_file.is_file() else ""
fence = chr(96) * 3  # a Markdown code block, spelled without literal backticks
if outcome == "staging-failed":
    text = (fence + "\n" + report[:3900] + "\n" + fence) if report else \
        "The staging checks failed, so the release stopped before its pull request into main."
elif not decision:
    text = "The canary gate did not decide because an earlier step failed, so the canary was rolled back."
elif report:
    text = fence + "\n" + report[:3900] + "\n" + fence
else:
    text = "No gate report was recorded."
title = {
    "promoted": f"Canary promoted on {target}",
    "rolled-back": f"Canary rolled back on {target}",
    "staging-failed": f"Release failed on {target}",
}[outcome]
print(json.dumps({
    "username": "Release pipeline",
    "embeds": [{
        "title": title,
        "url": os.environ.get("RUN_URL") or None,
        "color": 0x2ECC71 if outcome == "promoted" else 0xE74C3C,
        "description": text,
        "fields": [
            {"name": "VM", "value": target, "inline": True},
            {"name": "Image", "value": os.environ.get("IMAGE") or "unknown", "inline": True},
            {"name": "Decision", "value": decision or "none", "inline": True},
        ],
    }],
}))')"

if [[ -n ${NOTIFY_DRY_RUN:-} ]]; then
  printf '%s\n' "$payload"
  exit 0
fi

if [[ -z ${DISCORD_WEBHOOK_URL:-} ]]; then
  echo "::notice::DISCORD_WEBHOOK_URL is not set, so the release outcome was not posted."
  exit 0
fi

# ?wait=true makes Discord return the created message, which proves delivery.
if ! reply="$(curl -fsS -X POST "$DISCORD_WEBHOOK_URL?wait=true" -H 'Content-Type: application/json' \
  -d "$payload" 2>/dev/null)"; then
  echo "::error::Discord refused the release message. Check the DISCORD_WEBHOOK_URL secret." >&2
  exit 1
fi
id="$(printf '%s' "$reply" | python3 -c 'import json, sys; print(json.load(sys.stdin).get("id", "unknown"))')"
echo "Posted the release outcome to Discord as message $id."
