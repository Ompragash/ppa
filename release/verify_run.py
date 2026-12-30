"""Accept only an exact, successful comparison of both majors on this fork's main."""
import json
import os
import re
from urllib.request import Request, urlopen

env = os.environ
repo = "Ompragash/ppa"
run = env["TEST_RUN"]
if (env["GITHUB_REPOSITORY"] != repo or env["GITHUB_REF"] != "refs/heads/main"
        or env["GITHUB_EVENT_NAME"] != "workflow_dispatch" or not re.fullmatch("[1-9][0-9]*", run)
        or not re.fullmatch("[1-9][0-9]*ppa", env["DEB_RELEASE"])):
    raise SystemExit("Invalid repository, event, run or revision")

def get(path):
    request = Request(f"https://api.github.com/repos/{repo}/actions/runs/{run}" + path,
                      headers={"Authorization": "Bearer " + env["GH_TOKEN"]})
    with urlopen(request, timeout=30) as response:
        return json.load(response)

report = get("")
if (report["head_repository"]["full_name"] != repo or report["head_branch"] != "main"
        or report["head_sha"] != env["GITHUB_SHA"] or report["conclusion"] != "success"
        or report["path"] != ".github/workflows/compare.yml"
        or report["event"] not in {"push", "workflow_dispatch"}):
    raise SystemExit("Select a successful comparison of the current main commit")
jobs = get("/jobs?per_page=100")["jobs"]
if len(jobs) != 14 or any(j["conclusion"] != "success" for j in jobs):
    raise SystemExit("Requires planner, all 12 comparisons and Resolute upgrade")
print(f"Verified both lines and cross-major upgrade for {report['head_sha']}.")
