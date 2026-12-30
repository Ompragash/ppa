# Personal Ansible PPA test environment

This is Ompragash's experimental packaging fork. Packages from this test environment are for disposable Ubuntu instances only. No scheduled uploads, production promotion or upstream dispatch are enabled. [Original fork state](https://github.com/Ompragash/ppa/tree/archive/pre-lab-main-20261231) · [Upstream documentation](https://github.com/ansible-community/ppa/blob/de52af843f4655d41714ad1cbcc3151f93ed03ab/README.md)

## Compare the recipes

Run [Compare Ansible packaging](../../actions/workflows/compare.yml) from main for both lines. The release branches limit the comparison to one major. Release inputs are pinned in [matrix.py](lab/matrix.py) and [build.sh](lab/build.sh).

| Line | Packages | Ubuntu targets | Profiles |
| --- | --- | --- | --- |
| 14 | 14.7.0 and core 2.21.7 | Noble, Resolute | Existing 14, Deric 14, Deric 14 with a local candidate patch |
| 15 | 15.1.0 and core 2.22.1 | Resolute, Stonking | Existing 14 recipe forced to 15 as a negative control, PR 145, revised Deric 15 |

Run `python3 lab/test_planners.py -v` to reproduce [the scheduler comparison](lab/PLANNERS.md) offline. Tests characterize known defects. In particular, a successful planner characterization can mean that the scheduler missed a failed build.

The build harness takes only the source preparation portion of each pinned recipe. It substitutes verified tarballs and example files, uses fork contact details and omits signing, uploading and lintian. The source builder runs in Ubuntu 24.04 for the legacy recipe and 14, or 26.04 for Deric's 15 recipes. Each exported source is rebuilt on its target in a separate container, with networking disconnected after build dependencies are installed. Published binaries require a separate check.

The local 14 candidate keeps the ansible-test package, raises the resolvelib minimum to 0.8.0 and imports Deric's 15 dependency mapping. Historical 14 profiles may reproduce the exact missing ansible_test traceback from issue 121. For 15 the historical source runner may hit the Python 3.13 requirement. Known failures are recorded in the run summary. Other errors fail the job. Only candidates passing both local installation paths can produce a release artifact. Both lines are required to test the 14 to 15 upgrade on Resolute.

The original upstream scheduler and test files remain for reference. Its workflow has been removed from this fork's main branch. Do not execute the legacy dispatch or publishing code against live services.
