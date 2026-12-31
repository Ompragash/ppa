# Personal Ansible PPA test environment

This is Ompragash's experimental packaging fork. Packages from this test environment are for disposable Ubuntu instances only. No scheduled uploads, production promotion or upstream dispatch are enabled. [Original fork state](https://github.com/Ompragash/ppa/tree/archive/pre-lab-main-20261231) · [Upstream documentation](https://github.com/ansible-community/ppa/blob/de52af843f4655d41714ad1cbcc3151f93ed03ab/README.md)

[31 December 2026 results](TEST-RESULTS.md) · [Ansible 14 packaging](https://github.com/Ompragash/ppa/tree/ansible-14) · [Ansible 15 packaging](https://github.com/Ompragash/ppa/tree/ansible-15)

## Try the published packages

From a checkout of this fork’s main branch on an amd64 or arm64 Docker host, choose one of these commands. Each starts an empty Ubuntu container, verifies the personal archive fingerprint and candidate versions, installs `ansible` with default recommendations, runs the smoke tests and removes the container. The host APT configuration stays unchanged.

```bash
docker run --rm -v "$PWD/lab:/lab:ro" ubuntu:noble bash /lab/install.sh noble 14 apt-default testing-ansible-14
docker run --rm -v "$PWD/lab:/lab:ro" ubuntu:resolute bash /lab/install.sh resolute 14 apt-default testing-ansible-14
docker run --rm -v "$PWD/lab:/lab:ro" ubuntu:resolute bash /lab/install.sh resolute 15 apt-default testing-ansible-15
docker run --rm -v "$PWD/lab:/lab:ro" ubuntu:stonking bash /lab/install.sh stonking 15 apt-default testing-ansible-15
```

Use `apt` in place of `apt-default` for the core-first check or `apt-upgrade` to start with Ubuntu's own packages. Keep each major in its own test environment. For a 14 to 15 upgrade use the [signed archive workflow](.github/workflows/apt.yml) via **Personal Launchpad tests → verify**. It removes the 14 source before adding 15.

## Reproduce the upgrade and trust regressions

Run [Historical packaging regressions](https://github.com/Ompragash/ppa/actions/workflows/regressions.yml) on main as the owner. Changes to this workflow or `regressions/` on main also run the tests. The workflow has read-only repository access and uses no release credentials. It runs native amd64 and arm64 jobs.

- The Jammy job rebuilds historical versions solely for [issue #85](https://github.com/ansible-community/ppa/issues/85). It creates temporary signed file repositories in a disposable runner. The original must reproduce the exact dpkg collision. A second clean system must upgrade with the [proposed source patch](regressions/issue-85.patch). The old packages never go to Launchpad.
- The Debian 13 jobs intentionally reject a wrong key before testing a fingerprint-checked `Signed-By` keyring, APT candidates, installation and localhost ping. The only PPAs used are the two personal test archives. A public certificate named in [#129](https://github.com/ansible-community/ppa/issues/129) is checked separately through Ubuntu’s keyserver and never used to authorize a repository.

See [the regression evidence](TEST-RESULTS.md#historical-regressions) before interpreting successful runs. Debian 13 with Ubuntu Resolute is a compatibility experiment.

## Compare the recipes

Run [Compare Ansible packaging](https://github.com/Ompragash/ppa/actions/workflows/compare.yml) from main for both lines. The release branches limit the comparison to one major. Release inputs are pinned in [matrix.py](lab/matrix.py) and [build.sh](lab/build.sh).

| Line | Packages | Ubuntu targets | Profiles |
| --- | --- | --- | --- |
| 14 | 14.7.0 and core 2.21.7 | Noble, Resolute | Existing 14, Deric 14, Deric 14 with a local candidate patch |
| 15 | 15.1.0 and core 2.22.1 | Resolute, Stonking | Existing 14 recipe forced to 15 as a negative control, PR 145, revised Deric 15 |

Run `python3 lab/test_planners.py -v` to reproduce [the scheduler comparison](lab/PLANNERS.md) offline. Tests characterize known defects. In particular, a successful planner characterization can mean that the scheduler missed a failed build.

The build harness takes only the source preparation portion of each pinned recipe. It enables strict error handling, substitutes verified tarballs and example files, uses fork contact details and omits signing, uploading and lintian. The source builder runs in Ubuntu 24.04 for the legacy recipe and 14, or 26.04 for Deric's 15 recipes. Each exported source is rebuilt on its target in a separate container, with networking disconnected after build dependencies are installed. Published binaries require a separate check. Run `python3 lab/test_docs.py -v` to see why strict error handling matters. The original 14 recipe can continue after documentation dependency installation or man page generation fails. The tests isolate that behavior from the stricter build harness.

The local 14 candidate keeps the ansible-test package, raises the resolvelib minimum to 0.8.0 and imports Deric's 15 dependency mapping. Historical 14 profiles may reproduce the exact missing ansible_test traceback from issue 121. For 15 the historical source runner may hit the Python 3.13 requirement. Known failures are recorded in the run summary. Other errors fail the job. Only candidates passing both local installation paths can produce a release artifact. Both lines are required to test the 14 to 15 upgrade on Resolute.

The original upstream scheduler and test files remain for reference. Its workflow has been removed from this fork's main branch. Do not execute the legacy dispatch or publishing code against live services.

## Personal publication

[Personal Launchpad tests](https://github.com/Ompragash/ppa/actions/workflows/personal.yml) accepts manual dispatch by the fork owner on main only. No archive name, owner or signing key can be passed as a workflow input. The only upload destinations are `~ompragash/testing-ansible-14` and `~ompragash/testing-ansible-15`. Use a new positive revision such as `2ppa` for a changed source under an already uploaded version.

1. Run **preflight** to check the existing fork signing key against the public fingerprint registered with Launchpad. This signs a fixed local text and verifies it in a temporary keyring without contacting an archive.
2. Run the full comparison on the exact main commit, then select **publish** with that run ID and the matching revision. A queued run is allowed. The workflow waits up to four hours for success, verifies the exact 14 job names and four artifacts, and rejects a stale main commit. Both suites for each release must pass. The signer independently verifies manifests and the pinned original source. Only signed source packages are uploaded. The core must be published in the target APT index before its bundle is submitted.
3. **Verify** retries the read-only publication checks and tests the real signed APT archives. It is safe to run after a timeout. Check the exact Launchpad version history before retrying a transfer. The publish workflow resumes pending versions without resubmitting them. It rejects deleted and failed versions. Each suite can still be tested if another fails to upload. The APT test checks that the solver selects both expected versions. It tests a clean core-first install, a separate unpinned `apt-get install ansible` with default recommendations and a stock Ubuntu upgrade. It rejects an ambiguous origin, missing dependency bounds, an unexpected source or an archive key other than the personal PPA key. Key rotation requires a fresh review of both personal archives.

| Personal PPA | Suites |
| --- | --- |
| [testing-ansible-14](https://launchpad.net/~ompragash/+archive/ubuntu/testing-ansible-14) | Noble and Resolute |
| [testing-ansible-15](https://launchpad.net/~ompragash/+archive/ubuntu/testing-ansible-15) | Resolute and Stonking |

All release jobs run on ephemeral GitHub-hosted runners. Only the dedicated signing steps receive the existing fork signing secrets. No PAT or shared Launchpad project secret is used. Do not expose credentials to a checkout of another repository.

An upload receipt does not establish a successful release. Retain the Launchpad build links, apt-cache policy output, exact installed versions and smoke test logs. The full comparison runs on amd64. [Signed archive tests](.github/workflows/apt.yml) run on native amd64 and arm64 runners and require the APT index for each architecture. The two release branches exercise the same suite-specific builds on arm64. On a release branch the candidate reads the packaging checked into that branch, so you can compare an edit against the historical recipes. To publish a changed branch, review the diff, update the pins or overlay on main and repeat the full comparison. Publishing directly from a branch is disabled.

Run `python3 release/test_wait.py -v` offline to check version, identity, failure, retry, APT index and timeout handling. The live signed APT workflow additionally switches the same Resolute system between the personal 14 and 15 PPAs and verifies that local configuration survives.
