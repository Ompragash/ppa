"""Construct the finite, unsigned comparison matrix for the personal fork."""
import json
import os
import re

pins = {
    "upstream": ("ansible-community/ppa", "2a3e52590cf86a4d1548b288b75d4f5964aaa27d"),
    "deric14": ("dericcrago/ppa", "7002df98812a15f7872574878ef4fe482cedb951"),
    "pr145": ("dericcrago/ppa", "47202b11351861b8266f961298d7b6b20eea25f4"),
    "deric15": ("dericcrago/ppa", "a8bb4f42e9971ed2c639dc28acf413d0814e86df"),
}
line = {"main": os.environ["LINE"], "ansible-14": "14", "ansible-15": "15"}[os.environ["GITHUB_REF_NAME"]]
if line not in ("14", "15", "both") or not re.fullmatch("[1-9][0-9]*ppa", os.environ["DEB_RELEASE"]):
    raise SystemExit("Invalid release selection")
jobs = []
for major, suites, variants in [
    ("14", ("noble", "resolute"), {"upstream": "upstream", "deric": "deric14", "candidate": "deric14"}),
    ("15", ("resolute", "stonking"), {"upstream": "upstream", "pr145": "pr145", "deric": "deric15"}),
]:
    if line not in (major, "both"):
        continue
    for suite in suites:
        for profile, pin in variants.items():
            repo, sha = pins[pin]
            jobs.append(dict(major=major, suite=suite, profile=profile, repository=repo, sha=sha))
with open(os.environ["GITHUB_OUTPUT"], "a") as out:
    print("line=" + line, file=out)
    print("matrix=" + json.dumps({"include": jobs}), file=out)
