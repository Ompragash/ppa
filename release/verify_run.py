"""Wait for the exact requested revision of both lines on this fork's main."""
import json
import os
import re
import time
from urllib.request import Request, urlopen

REPO = "Ompragash/ppa"


def get(path):
    request = Request(f"https://api.github.com/repos/{REPO}/" + path,
                      headers={"Authorization": "Bearer " + os.environ["GH_TOKEN"]})
    with urlopen(request, timeout=30) as response:
        return json.load(response)


def verify(env):
    run = env["TEST_RUN"]
    event = env["GITHUB_EVENT_NAME"]
    if event == "workflow_run":
        # One retry of the owner-authorized 1ppa comparison while the browser is offline.
        if (env.get("GITHUB_ACTOR") != "Ompragash" or env["DEB_RELEASE"] != "1ppa"
                or env["GITHUB_REPOSITORY"] != REPO or env["GITHUB_REF"] != "refs/heads/main"):
            raise SystemExit("Unexpected automated request")
        head = get("commits/main")
        if (head["sha"] != env["GITHUB_SHA"]
                or [p["sha"] for p in head["parents"]] != ["9738d314f108eef9f12aaf82eb28c78bf9b8532f"]
                or head["commit"]["message"] != "Check actual dpkg installation state and retry personal Ansible 14 and 15 tests"):
            raise SystemExit("Not the single approved retry commit")
    if (env["GITHUB_REPOSITORY"] != REPO or env["GITHUB_REF"] != "refs/heads/main"
            or event not in ("workflow_dispatch", "workflow_run") or not re.fullmatch("[1-9][0-9]*", run)
            or not re.fullmatch("[1-9][0-9]*ppa", env["DEB_RELEASE"])):
        raise SystemExit("Invalid repository, event, run or revision")
    path = "actions/runs/" + run
    deadline = time.monotonic() + 4 * 3600
    while True:
        report = get(path)
        if (report["head_repository"]["full_name"] != REPO or report["head_branch"] != "main"
                or report["head_sha"] != env["GITHUB_SHA"]
                or report["path"] != ".github/workflows/compare.yml"
                or report["event"] not in {"push", "workflow_dispatch"}):
            raise SystemExit("Select a full comparison of this main commit")
        print(f"Comparison {run}: {report['status']}, {report['conclusion']}", flush=True)
        if report["status"] == "completed":
            if report["conclusion"] != "success":
                raise SystemExit("Comparison did not pass. No signing or transfer.")
            break
        if time.monotonic() >= deadline:
            raise SystemExit("Comparison still pending. Retry after it completes.")
        time.sleep(60)

    if get("commits/main")["sha"] != env["GITHUB_SHA"]:
        raise SystemExit("Main has moved. Use the latest tested version.")
    jobs = get(path + "/jobs?per_page=100")["jobs"]
    expected = {"planner", "Resolute 14 to 15"}
    artifacts = set()
    for major, suites, profiles in [
        ("14", ("noble", "resolute"), ("upstream", "deric", "candidate")),
        ("15", ("resolute", "stonking"), ("upstream", "pr145", "deric")),
    ]:
        for suite in suites:
            artifacts.add(f"packages-{major}-{suite}-{env['DEB_RELEASE']}")
            expected.update(f"{profile} / {major} / {suite}" for profile in profiles)
    if (len(jobs) != len(expected) or {j["name"] for j in jobs} != expected
            or any(j["conclusion"] != "success" for j in jobs)):
        raise SystemExit("Requires planner, all 12 comparisons and Resolute upgrade")
    found = get(path + "/artifacts?per_page=100")["artifacts"]
    if {a["name"] for a in found if not a["expired"] and a["name"].startswith("packages-")} != artifacts:
        raise SystemExit("Missing, expired or mismatched packages. Rebuild both lines.")
    print(f"Verified both lines, all four artifacts and cross-major upgrade for {report['head_sha']}.")


if __name__ == "__main__":
    verify(os.environ)
