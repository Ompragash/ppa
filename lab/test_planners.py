"""Compare pinned planners offline. A passing characterization can document a defect."""
from __future__ import annotations

import contextlib
import hashlib
import io
import os
from pathlib import Path
import sys
import time
from types import SimpleNamespace as Record
import unittest
from unittest.mock import patch

try:
    import packaging.requirements
except ImportError:
    from pip._vendor import packaging
    from pip._vendor.packaging import requirements, specifiers, version

    sys.modules.update({"packaging": packaging, "packaging.requirements": requirements,
                        "packaging.specifiers": specifiers, "packaging.version": version})

ROOT = Path(__file__).resolve().parent
PINS = {
    "production": "206f816e9f59357c6c12bb393567ac308a9acaedd9ae79baa712700a9d47bc6e",
    "pr146": "3b9931e20eaf8a07c4c6282ba22f7d017a9ec7cebb1ca7ebbb7e990b096512b6",
    "fork": "4bcfee9f1f8fd881f353966d8d72eb996087a04749118df84c554cc7dd103b83",
}
API = "https://example.invalid/repos/Ompragash/ppa/actions"
CORE, BUNDLE = "ansible-core", "ansible"
SUITE = "resolute"
OWNER = "~ompragash"


def response(data, status=200):
    return Record(status_code=status, ok=status < 400, json=lambda: data, raise_for_status=lambda: None)


class Fixture:
    """Fake GitHub, PyPI, document tags, Launchpad and elapsed time for one run."""

    def __init__(self, major=15, *, bundle=False):
        self.name = f"testing-ansible-{major}"
        self.core, self.bundle = {14: ("2.21.7", "14.7.0"), 15: ("2.22.1", "15.1.0")}[major]
        self.packages = [dict(name=CORE, version_specifier_set=f">=2.{major+7}.0,<2.{major+8}.0", dists=[SUITE])]
        if bundle:
            self.packages.append(dict(name=BUNDLE, version_specifier_set=f">={major}.0.0,<{major+1}.0.0", dists=[SUITE]))
        self.matrix = {self.name: dict(github_branch=f"ansible-{major}", packages=self.packages)}
        self.releases = {CORE: {self.core: [{"yanked": False}]}, BUNDLE: {self.bundle: [{"yanked": False}]}}
        self.sources, self.binaries, self.builds = [], [], []
        self.posts, self.polls = [], []
        self.conclusion, self.latest = "success", "success"
        self.seconds = 0
        self.accept, self.tag = True, True
        self.deb = self.core + "+pypi-1ppa~ubuntu26.04"

    def source(self, package=CORE, version=None, status="Published"):
        data = Record(source_package_name=package, source_package_version=version or self.deb,
                      distro_series_link="/ubuntu/" + SUITE, status=status)
        self.sources.append(data)
        return data

    def binary(self, package=CORE, version=None, arch="amd64"):
        value = version or self.deb
        self.binaries.append(Record(binary_package_name=package, source_package_name=package,
                                    binary_package_version=value, distro_arch_series_link=f"/ubuntu/{SUITE}/{arch}",
                                    display_name=f"{package} {value} in {SUITE} {arch}"))

    def getPublishedSources(self, status):
        return [s for s in self.sources if s.status in status]

    def getPublishedBinaries(self, status):
        return self.binaries

    def getBuildRecords(self, source_name):
        return [b for b in self.builds if b.source_package_name == source_name]

    def sleep(self, seconds):
        self.seconds += seconds
        if self.seconds > 10000:
            raise AssertionError("poll loop exceeded virtual deadline")

    def get(self, url, **kwargs):
        if url.startswith("https://pypi.org/pypi/"):
            parts = url.split("/")
            package = parts[4]
            reqs = [f"ansible-core~={self.core}"] if package == BUNDLE else []
            return response({"releases": self.releases[package], "info": {"requires_dist": reqs},
                             "urls": [{"upload_time_iso_8601": "2020-01-01T00:00:00+00:00"}]})
        if url == API + "/workflows":
            return response({"workflows": [{"name": CORE, "id": 1}, {"name": BUNDLE, "id": 2}]})
        self.polls.append(url)
        if url == API + "/runs":
            return response({"workflow_runs": [{"id": 900, "status": "completed", "conclusion": self.latest}]})
        if url in [API + "/runs/1", API + "/runs/2"]:
            return response({"status": "completed" if self.conclusion else "queued", "conclusion": self.conclusion})
        raise AssertionError(url)

    def post(self, url, json, **kwargs):
        assert url in [API + "/workflows/1/dispatches", API + "/workflows/2/dispatches"], url
        data = json["inputs"]
        assert (data["LAUNCHPAD_PROJECT"], data["LAUNCHPAD_PPA"]) == (OWNER, self.name)
        self.posts.append(json)
        number = len(self.posts)
        if self.accept and self.conclusion == "success":
            self.source(CORE if "/1/" in url else BUNDLE, data["DEB_VERSION"] + "-1ppa~resolute")
        return response({"run_url": f"{API}/runs/{number}", "html_url": f"https://example.invalid/{number}"})

    def run(self, planner, *args):
        path = ROOT / (planner + ".py.txt")
        script = path.read_bytes()
        if hashlib.sha256(script).hexdigest() != PINS[planner]:
            raise AssertionError(f"Snapshot changed: {planner}")
        session = lambda: Record(get=self.get, post=self.post, headers={})
        project = Record(projects={OWNER: Record(ppas=[self])})
        mocks = {
            "requests": Record(get=self.get, Session=session, RequestException=ValueError,
                               head=lambda *a, **k: response({}, 200 if self.tag else 404)),
            "yaml": Record(CSafeLoader=object, load=lambda *a, **k: self.matrix),
            "launchpadlib.launchpad": Record(Launchpad=Record(login_anonymously=lambda *a, **k: project)),
            "httplib2": Record(HttpLib2Error=OSError),
            "lazr.restfulclient.errors": Record(RestfulError=OSError),
        }
        environment = dict(GITHUB_WORKSPACE="/offline", GITHUB_API_URL="https://example.invalid",
                           GITHUB_REPOSITORY="Ompragash/ppa", GITHUB_TOKEN="fixture",
                           GITHUB_PAT="fixture", LAUNCHPAD_PROJECT=OWNER)
        stdout = io.StringIO()
        scope = {"__name__": "__main__", "__file__": str(path), "open": lambda *a, **k: io.StringIO()}
        code = compile(script, str(path), "exec")  # inherit postponed annotations on Python 3.9
        rc = 0
        with contextlib.ExitStack() as stack:
            for item in (patch.dict(os.environ, environment, clear=True), patch.dict(sys.modules, mocks),
                         patch.object(sys, "argv", [str(path), *args]), patch.object(time, "sleep", self.sleep),
                         patch.object(time, "monotonic", lambda: self.seconds), contextlib.redirect_stdout(stdout)):
                stack.enter_context(item)
            try:
                exec(code, scope)
            except SystemExit as exc:
                rc = exc.code
        self.log = stdout.getvalue()
        return rc


class PlannerTests(unittest.TestCase):
    def test_production_ignores_child_failure(self):
        fixture = Fixture(14)
        fixture.conclusion = fixture.latest = "failure"
        self.assertEqual(fixture.run("production"), 0)
        self.assertEqual(fixture.polls, [API + "/runs"])
        self.assertEqual(len(fixture.posts), 1)

    def test_exact_child_failure_beats_unrelated_success(self):
        for planner in ("pr146", "fork"):
            for result in ("failure", "cancelled", "timed_out"):
                with self.subTest(planner=planner, result=result):
                    fixture = Fixture()
                    fixture.conclusion = result
                    self.assertEqual(fixture.run(planner), 1)
                    self.assertEqual(fixture.polls, [API + "/runs/1"])
                    self.assertTrue(fixture.posts[0]["return_run_details"])
                    self.assertIn(result, fixture.log)

    def test_deadline_for_queued_job(self):
        for planner in ("pr146", "fork"):
            fixture = Fixture()
            fixture.conclusion = None
            self.assertEqual(fixture.run(planner), 1)
            self.assertEqual(fixture.seconds, 7200)

    def test_release_pair_order(self):
        for major in (14, 15):
            for planner, count in (("production", 2), ("pr146", 2), ("fork", 1)):
                with self.subTest(planner=planner, major=major):
                    fixture = Fixture(major, bundle=True)
                    self.assertEqual(fixture.run(planner), 0)
                    self.assertEqual(len(fixture.posts), count)
                    self.assertEqual(fixture.posts[0]["inputs"]["DEB_VERSION"], fixture.core)
                    if planner == "fork":
                        self.assertIn(f"waiting for ansible-core~={fixture.core}", fixture.log)

    def test_fork_dispatches_bundle_after_compatible_core(self):
        for major in (14, 15):
            fixture = Fixture(major, bundle=True)
            fixture.source()
            fixture.binary()
            self.assertEqual(fixture.run("fork"), 0)
            self.assertEqual([p["inputs"]["DEB_VERSION"] for p in fixture.posts], [fixture.bundle])
            self.assertIn("accepted by Launchpad", fixture.log)

    def test_fork_detects_stalled_acceptance(self):
        fixture = Fixture()
        fixture.accept = False
        self.assertEqual(fixture.run("fork"), 1)
        self.assertIn("not accepted", fixture.log)
        self.assertEqual(fixture.seconds, 1830)

    def test_source_only_missing_build(self):
        for status in ("Pending", "Published", "Deleted", "Obsolete"):
            for planner, rc in (("pr146", 0), ("fork", 1)):
                with self.subTest(status=status, planner=planner):
                    fixture = Fixture()
                    fixture.source(status=status)
                    self.assertEqual(fixture.run(planner), rc)
                    self.assertFalse(fixture.posts)
                    self.assertIn("no build" if rc else "Nothing to build", fixture.log)

    def test_fork_detects_missing_docs_tag(self):
        fixture = Fixture()
        fixture.tag = False
        self.assertEqual(fixture.run("fork"), 1)
        self.assertIn("waiting since 2020", fixture.log)
        self.assertFalse(fixture.posts)

    def test_dry_run_never_dispatches(self):
        for planner in ("pr146", "fork"):
            fixture = Fixture()
            self.assertEqual(fixture.run(planner, "--dry-run"), 0)
            self.assertIn(fixture.core, fixture.log)
            self.assertFalse(fixture.posts)

    def test_fork_reports_failed_build_but_old_binary_masks_revision_failure(self):
        for old_binary in (False, True):
            fixture = Fixture()
            build = fixture.source(version=fixture.deb.replace("1ppa", "2ppa"))
            build.buildstate = "Failed to build"
            import datetime
            build.datecreated = datetime.datetime(2026, 1, 1, tzinfo=datetime.timezone.utc)
            fixture.builds.append(build)
            if old_binary:
                fixture.binary()
            self.assertEqual(fixture.run("fork"), 0 if old_binary else 1)
            self.assertIn("Everything is published" if old_binary else "Failed to build", fixture.log)

    def test_fork_collapses_architectures(self):
        fixture = Fixture()
        fixture.source()
        fixture.binary(arch="arm64")
        self.assertEqual(fixture.run("fork"), 0)
        self.assertIn("Everything is published", fixture.log)

    def test_stable_ignores_rc_and_yanked(self):
        for planner in PINS:
            fixture = Fixture(14)
            fixture.releases[CORE].update({"2.21.8rc1": [{"yanked": False}], "2.21.9": [{"yanked": True}]})
            self.assertEqual(fixture.run(planner), 0)
            self.assertEqual(fixture.posts[0]["inputs"]["DEB_VERSION"], fixture.core)

    def test_all_select_a_wheel_only_release(self):
        for planner in PINS:
            fixture = Fixture(14)
            fixture.releases[CORE]["2.21.8"] = [{"yanked": False, "packagetype": "bdist_wheel"}]
            self.assertEqual(fixture.run(planner), 0)
            self.assertEqual(fixture.posts[0]["inputs"]["DEB_VERSION"], "2.21.8")


if __name__ == "__main__":
    unittest.main(verbosity=2)
