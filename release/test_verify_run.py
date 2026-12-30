"""No network or credentials. Test the authorization gate before any signing."""
from unittest import TestCase, main
from unittest.mock import patch
import verify_run as gate


class GateTests(TestCase):
    def setUp(self):
        self.env = dict(GITHUB_REPOSITORY="Ompragash/ppa", GITHUB_SHA="test", TEST_RUN="42",
                        GITHUB_REF="refs/heads/main", GITHUB_EVENT_NAME="workflow_dispatch", DEB_RELEASE="1ppa")
        self.report = dict(head_repository={"full_name": "Ompragash/ppa"}, head_branch="main",
                           head_sha="test", conclusion="success", status="completed",
                           path=".github/workflows/compare.yml", event="push")
        self.jobs = [dict(name=name, conclusion="success") for name in ["planner", "Resolute 14 to 15"]]
        self.artifacts = []
        for major, suites in [(14, ["noble", "resolute"]), (15, ["resolute", "stonking"])]:
            for suite in suites:
                self.artifacts.append(dict(name=f"packages-{major}-{suite}-1ppa", expired=False))
                for profile in ["upstream", "deric", "candidate" if major == 14 else "pr145"]:
                    self.jobs.append(dict(name=f"{profile} / {major} / {suite}", conclusion="success"))
        self.routes = {"actions/runs/42": self.report, "commits/main": {"sha": "test"},
                       "actions/runs/42/jobs?per_page=100": {"jobs": self.jobs},
                       "actions/runs/42/artifacts?per_page=100": {"artifacts": self.artifacts}}
        fake = patch.object(gate, "get", side_effect=self.routes.__getitem__)
        fake.start()
        self.addCleanup(fake.stop)

    def test_wait_for_success(self):
        self.report.update(status="queued", conclusion=None)
        def complete(_):
            self.report.update(status="completed", conclusion="success")
        with patch.object(gate.time, "sleep", side_effect=complete) as pause:
            gate.verify(self.env)
        pause.assert_called_once()

    def test_timeout(self):
        self.report.update(status="queued", conclusion=None)
        with patch.object(gate.time, "monotonic", side_effect=[0, 15000]):
            self.assertRaisesRegex(SystemExit, "pending", gate.verify, self.env)

    def test_wrong_event_or_source(self):
        for field, value in [("head_sha", "old"), ("head_branch", "ansible-14"),
                             ("head_repository", {"full_name": "other/ppa"}), ("event", "pull_request"),
                             ("path", ".github/workflows/other.yml"), ("conclusion", "failure")]:
            with self.subTest(field=field), patch.dict(self.report, {field: value}):
                self.assertRaises(SystemExit, gate.verify, self.env)

    def test_wrong_revision_or_ref(self):
        for field, value in [("DEB_RELEASE", "2ppa"), ("DEB_RELEASE", "bad"), ("TEST_RUN", "../"),
                             ("GITHUB_REF", "refs/heads/dev"), ("GITHUB_REPOSITORY", "other/ppa")]:
            with self.subTest(field=field), patch.dict(self.env, {field: value}):
                self.assertRaises(SystemExit, gate.verify, self.env)

    def test_partial_or_stale(self):
        for data, changes in [(self.jobs[1], {"conclusion": "skipped"}), (self.jobs[-1], {"name": "extra"}),
                              (self.artifacts[0], {"expired": True}), (self.routes["commits/main"], {"sha": "new"})]:
            with self.subTest(changes=changes), patch.dict(data, changes):
                self.assertRaises(SystemExit, gate.verify, self.env)
        self.artifacts.pop()
        self.assertRaises(SystemExit, gate.verify, self.env)


if __name__ == "__main__":
    main()
