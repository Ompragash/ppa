"""Offline checks for the personal PPA publication gate."""
import gzip
import io
import json
import lzma
import os
import sys
import unittest
from contextlib import redirect_stdout
from unittest.mock import mock_open, patch
from urllib.error import HTTPError
from urllib.parse import parse_qs, urlsplit

import wait


class PublicationTests(unittest.TestCase):
    def exercise(self, major, suite, package, version, state, preflight, error=None, arch="amd64"):
        owner = "https://api.launchpad.net/devel/~ompragash"
        ppa = "testing-ansible-" + major
        archive = f"{owner}/+archive/ubuntu/{ppa}"
        index = f"https://ppa.launchpadcontent.net/ompragash/{ppa}/ubuntu/dists/{suite}/main/binary-{arch}/Packages"
        source = dict(source_package_name=package, source_package_version=version,
                      distro_series_link=f"https://api.launchpad.net/devel/ubuntu/{suite}",
                      status="Deleted" if state == "deleted" else "Published")
        binary = dict(binary_package_name=package, binary_package_version=version,
                      source_package_name="unrelated" if state == "wrong-source" else package,
                      source_package_version="1.0" if state == "wrong-revision" else version,
                      distro_arch_series_link=source["distro_series_link"] + "/" +
                      ("amd64" if state == "wrong-arch" else arch))
        build = dict(source, buildstate="Failed to build" if state == "failure" else "Currently building")

        def read(url):
            if url == archive:
                return json.dumps(dict(owner_link="wrong" if state == "wrong-owner" else owner,
                                       name=ppa, private=False, status="Active", signing_key_fingerprint="B" * 40 if state == "wrong-key" else wait.ARCHIVE_KEY))
            if url in (index + ".gz", index + ".xz"):
                if state == "xz" and url.endswith(".gz"):
                    raise HTTPError(url, 404, "missing", None, None)
                v = version.replace("2ppa", "1ppa") if state == "stale-index" else version
                data = f"Package: {package}\nVersion: {v}\nArchitecture: all\n\n".encode()
                return (gzip if url.endswith(".gz") else lzma).compress(data)
            self.assertTrue(url.startswith(archive + "?"), url)
            operation = parse_qs(urlsplit(url).query)["ws.op"][0]
            rows = {"getPublishedSources": [] if state == "absent" else [source],
                    "getPublishedBinaries": [] if state in ("pending", "failure") else [binary],
                    "getBuildRecords": [build]}[operation]
            return json.dumps(dict(entries=rows, total_size=len(rows)))

        output = mock_open()
        args = ["wait.py", major, suite, package, "--arch", arch] + (["--preflight"] if preflight else [])
        env = dict(DEB_RELEASE="2ppa", GITHUB_OUTPUT="mock", WAIT_TIMEOUT="1", WAIT_INTERVAL="1")
        with patch.object(wait, "read", read), patch.object(wait, "urlopen", side_effect=AssertionError), \
                patch.object(wait.time, "monotonic", side_effect=[0, 2]), patch.object(sys, "argv", args), \
                patch.dict(os.environ, env), patch("builtins.open", output), redirect_stdout(io.StringIO()):
            if error:
                with self.assertRaisesRegex(SystemExit, error):
                    wait.main()
                output.assert_not_called()
                return
            wait.main()
        output.assert_called_once_with("mock", "a", encoding="utf-8")
        published = "false" if state == "absent" else "true"
        self.assertEqual("".join(c.args[0] for c in output().write.call_args_list),
                         f"version={version}\nfingerprint={wait.ARCHIVE_KEY}\npublished={published}\n")

    def test_publication_matrix(self):
        cases = {"wrong-source": "requested source", "wrong-revision": "requested source",
                 "wrong-key": "Invalid archive signing fingerprint", "gz": None, "xz": None, "wrong-owner": "personal PPA",
                 "failure": "Failed to build", "deleted": "Version already used"}
        targets = [("14", "noble", "-2ppa~noble"), ("14", "resolute", "-2ppa~resolute"),
                   ("15", "resolute", "+pypi-2ppa~ubuntu26.04"), ("15", "stonking", "+pypi-2ppa~ubuntu26.10")]
        for major, suite, suffix in targets:
            versions = ("14.7.0", "2.21.7") if major == "14" else ("15.1.0", "2.22.1")
            for pkg, upstream in zip(("ansible", "ansible-core"), versions):
                for preflight in (False, True):
                    states = dict(cases)
                    if preflight:
                        states.update({"absent": None, "pending": "do not resubmit", "stale-index": "do not resubmit"})
                    for state, error in states.items():
                        with self.subTest(suite=suite, major=major, pkg=pkg, state=state, preflight=preflight):
                            self.exercise(major, suite, pkg, upstream + suffix, state, preflight, error)

    def test_resume_never_resubmits_pending_or_published_versions(self):
        for state in ("absent", "Currently building", "waiting for APT index", "published"):
            output = mock_open()
            with self.subTest(state=state), patch.object(wait, "check", return_value=(state, wait.ARCHIVE_KEY)), \
                    patch.dict(os.environ, {"GITHUB_OUTPUT": "mock"}), patch("builtins.open", output), \
                    patch.object(sys, "argv", ["wait.py", "15", "resolute", "ansible", "--resume"]):
                wait.main()
                self.assertEqual("".join(c.args[0] for c in output().write.call_args_list),
                                 "upload=" + str(state == "absent").lower() + "\n")

    def test_arm64_requires_its_own_publication_and_index(self):
        for state, error in (("gz", None), ("xz", None), ("wrong-arch", "Timeout waiting"),
                             ("stale-index", "Timeout waiting")):
            with self.subTest(state=state):
                self.exercise("14", "noble", "ansible-core", "2.21.7-2ppa~noble",
                              state, False, error, "arm64")

    def test_stale_index_times_out(self):
        self.exercise("15", "resolute", "ansible", "15.1.0+pypi-2ppa~ubuntu26.04",
                      "stale-index", False, "Timeout waiting")


if __name__ == "__main__":
    unittest.main()
