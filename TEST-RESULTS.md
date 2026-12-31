# Ansible 14 and 15 on Ubuntu

All publications in this experiment use Ompragash’s two unofficial personal test PPAs. Use disposable systems. The upstream releases and official archives were left unchanged.

## Reproduction and local packages

[Main comparison](https://github.com/Ompragash/ppa/actions/runs/52864491970) · [14 on arm64](https://github.com/Ompragash/ppa/actions/runs/52864523444) · [15 on arm64](https://github.com/Ompragash/ppa/actions/runs/52864552714) · [Offline planning and failure cases](https://github.com/Ompragash/ppa/actions/runs/52864491970/job/163654267447) · [Source pins](https://github.com/Ompragash/ppa/blob/801e4c6c848ce6c6f58234fa0bbb80e8d5551cc7/lab/matrix.py)

The matrix ran 24 combinations of recipe, Ubuntu release and architecture. Four negative controls stopped at source preparation. Each of the other 20 built both packages, followed by a clean installation and an upgrade from the Ubuntu archive. A successful comparison includes expected failures.

| Major | Ubuntu | Recipe | x86-64 job | ARM64 job | Result on both architectures |
| --- | --- | --- | --- | --- | --- |
| 14 | noble | Patched candidate | [amd64](https://github.com/Ompragash/ppa/actions/runs/52864491970/job/163654334957) | [arm64](https://github.com/Ompragash/ppa/actions/runs/52864523444/job/163654310634) | Passed both install paths |
| 14 | noble | Deric | [amd64](https://github.com/Ompragash/ppa/actions/runs/52864491970/job/163654334971) | [arm64](https://github.com/Ompragash/ppa/actions/runs/52864523444/job/163654310620) | Missing `ansible_test`, unbounded core |
| 14 | noble | Upstream | [amd64](https://github.com/Ompragash/ppa/actions/runs/52864491970/job/163654335016) | [arm64](https://github.com/Ompragash/ppa/actions/runs/52864523444/job/163654310661) | Missing `ansible_test`, unbounded core |
| 14 | resolute | Deric | [amd64](https://github.com/Ompragash/ppa/actions/runs/52864491970/job/163654334984) | [arm64](https://github.com/Ompragash/ppa/actions/runs/52864523444/job/163654310673) | Missing `ansible_test`, unbounded core |
| 14 | resolute | Patched candidate | [amd64](https://github.com/Ompragash/ppa/actions/runs/52864491970/job/163654335005) | [arm64](https://github.com/Ompragash/ppa/actions/runs/52864523444/job/163654310659) | Passed both install paths |
| 14 | resolute | Upstream | [amd64](https://github.com/Ompragash/ppa/actions/runs/52864491970/job/163654335009) | [arm64](https://github.com/Ompragash/ppa/actions/runs/52864523444/job/163654310694) | Missing `ansible_test`, unbounded core |
| 15 | resolute | Revised Deric | [amd64](https://github.com/Ompragash/ppa/actions/runs/52864491970/job/163654334954) | [arm64](https://github.com/Ompragash/ppa/actions/runs/52864552714/job/163654383705) | Passed both install paths |
| 15 | resolute | 14 forced to 15 | [amd64](https://github.com/Ompragash/ppa/actions/runs/52864491970/job/163654335048) | [arm64](https://github.com/Ompragash/ppa/actions/runs/52864552714/job/163654383760) | Source preparation blocked, Python 3.12 |
| 15 | resolute | PR #145 | [amd64](https://github.com/Ompragash/ppa/actions/runs/52864491970/job/163654335210) | [arm64](https://github.com/Ompragash/ppa/actions/runs/52864552714/job/163654383709) | Passed both install paths |
| 15 | stonking | Revised Deric | [amd64](https://github.com/Ompragash/ppa/actions/runs/52864491970/job/163654334965) | [arm64](https://github.com/Ompragash/ppa/actions/runs/52864552714/job/163654383923) | Passed both install paths |
| 15 | stonking | 14 forced to 15 | [amd64](https://github.com/Ompragash/ppa/actions/runs/52864491970/job/163654334980) | [arm64](https://github.com/Ompragash/ppa/actions/runs/52864552714/job/163654383777) | Source preparation blocked, Python 3.12 |
| 15 | stonking | PR #145 | [amd64](https://github.com/Ompragash/ppa/actions/runs/52864491970/job/163654335017) | [arm64](https://github.com/Ompragash/ppa/actions/runs/52864552714/job/163654383774) | Passed both install paths |

- **Ansible 14.7.0 with core 2.21.7** reproduced [issue #121](https://github.com/ansible-community/ppa/issues/121) on both original 14 recipes. All 16 installations reached the launcher and failed to import `ansible_test`. The package also permitted incompatible core versions. Our 14 overlay retained the test files, applied the dependency mapping and raised the resolvelib floor to 0.8.0. All eight candidate installs passed with core >= 2.21.7 and < 2.22.
- **Ansible 15.1.0 with core 2.22.1** passed all 16 installation checks across [PR #145](https://github.com/ansible-community/ppa/pull/145) and the newer fork, with core >= 2.22.1 and < 2.23. The legacy 14 recipe forced to 15 failed on its Noble source runner because Python 3.12.3 did not satisfy the requirement for 3.13 or later. This is an artificial control. Upstream's original matrix did not ship that target.
- The [local amd64 upgrade](https://github.com/Ompragash/ppa/actions/runs/52864491970/job/163658435921) switched from 14 to 15 on the same Ubuntu 26.04 system and preserved a change to `/etc/ansible/ansible.cfg`.
- The existence of a dpkg record can mean `not-installed`. The first clean install checks misread this as an installed bundle. We switched to the actual package state and repeated the complete comparisons. The [earlier publication attempt](https://github.com/Ompragash/ppa/actions/runs/52862240414) stopped before upload.

## How much of the release path this tests

The [scheduler tests](lab/PLANNERS.md) exercise pinned upstream, [PR #146](https://github.com/ansible-community/ppa/pull/146) and revised planner code with simulated external services. The original can exit successfully when a child job fails. The PR propagates that failure. The newer fork additionally waits for compatible core. Check for a source distribution before selecting a version, compare the full Debian revision and require each advertised architecture. A source receipt or completed build alone cannot establish APT availability.

The package tests use pinned source preparation with stricter shell error handling, hash checks and offline binary builds after build dependencies are installed. They omit lintian and the original upload steps. The lab signs only the selected 14 candidate and revised 15 source packages for the personal archives. It never dispatches a production workflow. Packaging regressions and scheduler regressions have separate evidence.

## Launchpad publication

[Signer preflight](https://github.com/Ompragash/ppa/actions/runs/52860063780) · [Personal release run](https://github.com/Ompragash/ppa/actions/runs/52865947022) · [Ansible 14 packages](https://launchpad.net/~ompragash/+archive/ubuntu/testing-ansible-14/+packages) · [Ansible 15 packages](https://launchpad.net/~ompragash/+archive/ubuntu/testing-ansible-15/+packages)

Versions link to the Launchpad builds. Times link to the first successful check of each exact version in the amd64 APT index on 31 December 2026 UTC, with a polling interval of roughly one minute. The subsequent signed installations checked the trusted origin separately.

| Ubuntu | Core | Core indexed | Bundle | Bundle indexed |
| --- | --- | --- | --- | --- |
| noble | [2.21.7-1ppa~noble](https://launchpad.net/~ompragash/+archive/ubuntu/testing-ansible-14/+build/34789853) | [03:42:44](https://github.com/Ompragash/ppa/actions/runs/52865947022/job/163659172996) | [14.7.0-1ppa~noble](https://launchpad.net/~ompragash/+archive/ubuntu/testing-ansible-14/+build/34790244) | [04:49:26](https://github.com/Ompragash/ppa/actions/runs/52865947022/job/163758725263) |
| resolute | [2.21.7-1ppa~resolute](https://launchpad.net/~ompragash/+archive/ubuntu/testing-ansible-14/+build/34789856) | [03:42:22](https://github.com/Ompragash/ppa/actions/runs/52865947022/job/163659173061) | [14.7.0-1ppa~resolute](https://launchpad.net/~ompragash/+archive/ubuntu/testing-ansible-14/+build/34790243) | [04:49:35](https://github.com/Ompragash/ppa/actions/runs/52865947022/job/163758725340) |
| resolute | [2.22.1+pypi-1ppa~ubuntu26.04](https://launchpad.net/~ompragash/+archive/ubuntu/testing-ansible-15/+build/34789854) | [03:22:41](https://github.com/Ompragash/ppa/actions/runs/52865947022/job/163659172971) | [15.1.0+pypi-1ppa~ubuntu26.04](https://launchpad.net/~ompragash/+archive/ubuntu/testing-ansible-15/+build/34790217) | [04:57:48](https://github.com/Ompragash/ppa/actions/runs/52865947022/job/163758725269) |
| stonking | [2.22.1+pypi-1ppa~ubuntu26.10](https://launchpad.net/~ompragash/+archive/ubuntu/testing-ansible-15/+build/34789855) | [03:22:24](https://github.com/Ompragash/ppa/actions/runs/52865947022/job/163659173052) | [15.1.0+pypi-1ppa~ubuntu26.10](https://launchpad.net/~ompragash/+archive/ubuntu/testing-ansible-15/+build/34790216) | [04:58:19](https://github.com/Ompragash/ppa/actions/runs/52865947022/job/163758725284) |

Launchpad accepted all four core sources around 23:56 UTC on 30 December. Builders started around 01:06 UTC and the jobs observed successful builds by 01:16. APT readiness followed more than two hours later. Total time from source acceptance to detected availability was about 3h26m for 15’s core and 3h46m for 14’s. The bundle transfers waited for the corresponding core versions. The final bundle reached the checks just over five hours after the first core acceptance. A five-hour timeout for both stages together would have missed the end.

All eight outputs are architecture-independent Debian packages. Launchpad built them on amd64. Native Ubuntu containers tested each advertised index and the installed software on both architectures. Index availability, archive signature validation and installed behavior are separate checks.

## Signed APT results

[Expanded signed APT run](https://github.com/Ompragash/ppa/actions/runs/52905556679) · [Updated offline gates and repeat comparison](https://github.com/Ompragash/ppa/actions/runs/52896023773) · [Initial amd64 upgrade between PPAs](https://github.com/Ompragash/ppa/actions/runs/52865947022/job/163789528759)

All 24 installation paths passed in the expanded run. Each job below covers a clean core-only install followed by the bundle, an independent unpinned `apt-get install ansible` with default recommendations and an upgrade from Ubuntu's packages. Every container used the intended suite and architecture, checked the dedicated archive keyring, selected the expected candidates and confirmed the installed versions, dependency bounds and Python distribution requirements.

| Ansible | Ubuntu | x86-64 job | ARM64 job |
| --- | --- | --- | --- |
| 14 | 24.04 noble | [amd64](https://github.com/Ompragash/ppa/actions/runs/52905556679/job/163790383971) | [arm64](https://github.com/Ompragash/ppa/actions/runs/52905556679/job/163790384387) |
| 14 | 26.04 resolute | [amd64](https://github.com/Ompragash/ppa/actions/runs/52905556679/job/163790384350) | [arm64](https://github.com/Ompragash/ppa/actions/runs/52905556679/job/163790384376) |
| 15 | 26.04 resolute | [amd64](https://github.com/Ompragash/ppa/actions/runs/52905556679/job/163790384279) | [arm64](https://github.com/Ompragash/ppa/actions/runs/52905556679/job/163790384302) |
| 15 | 26.10 stonking | [amd64](https://github.com/Ompragash/ppa/actions/runs/52905556679/job/163790384472) | [arm64](https://github.com/Ompragash/ppa/actions/runs/52905556679/job/163790384657) |

Two additional upgrades passed on [amd64](https://github.com/Ompragash/ppa/actions/runs/52905556679/job/163791857456) and [arm64](https://github.com/Ompragash/ppa/actions/runs/52905556679/job/163791857480). Each test switched an existing Ubuntu 26.04 container from the 14 PPA to the 15 PPA, replaced both packages and retained the edited configuration. Upgrade tests requested `--force-confold` and checked the result. These tests do not cover unattended upgrades or every interactive conffile choice.

The tests checked package ownership, APT dependency health, an empty dpkg audit, CLI help, manual pages, local ping, inventory, Vault, a playbook with `community.general.ini_file`, an offline Galaxy collection install and `ansible-test sanity --test compile`. The package and Python checks ran against what APT installed. No source tree was added to the Python import path.

## Scope and remaining release work

| Report or risk | What the run establishes | What remains |
| --- | --- | --- |
| [Missing ansible-test module #121](https://github.com/ansible-community/ppa/issues/121) | The original 14 recipes reproduced the traceback. The two selected recipes passed version, import and compile sanity checks. | Keep the installed-package test on every supported suite. |
| [File collision #85](https://github.com/ansible-community/ppa/issues/85) | Ubuntu archive upgrades on the tested releases kept /usr/bin/ansible owned by ansible-core. | The original Jammy merged package is outside these releases. Its conflict remains unverified. |
| [Collection installation #77](https://github.com/ansible-community/ppa/issues/77) and [#78](https://github.com/ansible-community/ppa/issues/78) | The current bundles configured successfully and a collection module ran. | Historical collection payloads and every module in the bundles were outside this test. |
| [Repository trust #129](https://github.com/ansible-community/ppa/issues/129) | Ubuntu accepted a dedicated keyring scoped to the personal PPAs. | This says nothing about Debian 13 or an existing official Ansible keyring. |
| [Delayed publication #98](https://github.com/ansible-community/ppa/issues/98) | Source acceptance, a build finishing and publication were visibly separated in time. No duplicate source upload was needed. | Break long waits into resumable checks and alert on the exact suite and version. Keep upload jobs separate from read-only verification. |

For future revisions, add a source-distribution availability check, retain exact hashes and artifact manifests with the release record, and validate recovery from a deliberately broken revision in an isolated archive. Require the next revision to supersede the prior one on each target. Re-run the full matrix before using a changed release recipe. The runs here do not authorize a production rollout.

The fork's publishing workflow accepts manual owner requests only. One-time test triggers were removed. The release branches run unsigned comparisons. The [README](README.md) includes the commands to reproduce each signed APT installation in a disposable Ubuntu container.
