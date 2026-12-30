# Offline release-planner comparison

Run `python3 lab/test_planners.py` from the repository root using Python 3.9 or newer with `packaging` installed. When standalone packaging is unavailable, the script can use the copy bundled by pip. The test runs without credentials, external network calls, uploads, or writes to GitHub.

These are **characterization tests**. A passing test confirms that the pinned code behaved as recorded, including known defects. A green result cannot certify a build or archive. The shipping workflows must independently check each complete Debian version, series, architecture and authenticated APT candidate.

## Code under test

The snapshots contain the unmodified Python source from the linked commits. The harness verifies SHA-256 before executing each file. The original repository license is [GPLv3](../LICENSE).

| Snapshot | Source | Git blob |
| --- | --- | --- |
| production | [Official main at audit time](https://github.com/ansible-community/ppa/blob/de52af843f4655d41714ad1cbcc3151f93ed03ab/latest_builds/latest_builds.py) | `20f7d571c79fe06defe840ce785b7f7e9fe33b99` |
| pr146 | [Deric Crago’s original PR #146](https://github.com/dericcrago/ppa/blob/5d104fdb39e570fb7a23e815813b98994a33d274/latest_builds/latest_builds.py) | `674b9599036a43211fe9c005676384f519a17abf` |
| fork | [Deric Crago’s revised scheduler](https://github.com/dericcrago/ppa/blob/f4c18449c61460aecc46fcf91d430eb5b12cdc5a/latest_builds/latest_builds.py) | `edb27f95b7c00cb134f2b8f26a3ceb47c641e273` |

The harness substitutes one-suite matrix data, network clients, a synthetic environment and virtual time. It uses the real planning, dispatch and exit logic. On Python 3.9 the harness inherits postponed type annotations. The Ansible 15 fixture intentionally adds a target absent from the official matrix to compare behavior on the same inputs.

## Expected observations

| Scenario | Official main | PR #146 | Revised fork |
| --- | --- | --- | --- |
| A dispatched child fails | Exits successfully | Reports failure | Reports failure |
| Neither package is available | Dispatches both | Dispatches both | Defers bundle for compatible core |
| Accepted source, no binary or build record | Checks published binaries only | No dispatch or error | No dispatch and reports error |
| Only a wheel exists | Selects the release | Selects the release | Selects the release |

Further checks cover cancelled and timed-out jobs, an unrelated completed run, a dry run, a missing documentation tag, stale acceptance, yanked and prerelease filtering, a failed revision hidden by a prior binary and publication on only one architecture. The stable-selection fixtures use release-candidate and yanked version numbers invented for testing.

For any future fix, keep these immutable baselines and add a separate assertion for the corrected implementation.
