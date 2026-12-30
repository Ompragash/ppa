#!/usr/bin/env bash
# Unsigned lab. Run from a clean Git checkout on a Linux Docker host (no secrets).
# Usage: bash lab/build.sh upstream|deric|pr145|candidate 14|15 SUITE CHECKOUT OUTPUT
set -euo pipefail
fail() { echo "ERROR: $*" >&2; exit 1; }
[[ $# == 5 ]] || fail "expected profile, major, suite, packaging checkout and output directory"
profile=$1 major=$2 suite=$3 checkout=$4 output=$5
revision=${DEB_RELEASE:-1ppa}
[[ $revision =~ ^[1-9][0-9]*ppa$ ]] || fail "invalid Debian revision"
case "$major/$suite" in
    14/noble|14/resolute|15/resolute|15/stonking) ;;
    *) fail "unsupported suite for this major" ;;
esac
# The historical source runner and Launchpad target are independent.
builder=noble
case "$profile/$major" in
    upstream/14|upstream/15) ref=2a3e52590cf86a4d1548b288b75d4f5964aaa27d ;;
    deric/14|candidate/14) ref=7002df98812a15f7872574878ef4fe482cedb951 ;;
    deric/15) ref=a8bb4f42e9971ed2c639dc28acf413d0814e86df; builder=resolute ;;
    pr145/15) ref=47202b11351861b8266f961298d7b6b20eea25f4; builder=resolute ;;
    *) fail "unknown profile or branch" ;;
esac
[[ $(git -C "$checkout" rev-parse HEAD) == "$ref" ]] || fail "expected pinned packaging ref $ref"
mkdir -p "$output"
output=$(cd "$output" && pwd)
for sub in source binary; do
    [[ ! -e "$output/$sub" ]] || fail "refuse stale outputs at $output/$sub"
done
mkdir -p "$output"/{logs,source,binary}
work=$(mktemp -d)
src_id="" bin_id=""
cleanup() {
    if [[ -n "$src_id" ]]; then docker rm -f "$src_id" >/dev/null || true; fi
    if [[ -n "$bin_id" ]]; then docker rm -f "$bin_id" >/dev/null || true; fi
    rm -rf -- "$work"
}
trap cleanup EXIT
printf '%s\n' "profile=$profile" "commit=$ref" "suite=$suite" "builder=$builder" "revision=$revision" >"$output/logs/plan.txt"
git -C "$checkout" archive "$ref" .github/scripts/build.sh ansible-core/packaging ansible/packaging | tar -xf - -C "$work"

# The lab candidate is an explicit overlay only on the exported Deric 14 tree.
# Preserve test/lib/ansible_test and the installed command. Keep pybuild tests disabled
# as in the 15 branch. Match core 2.21.7's resolvelib floor and the bundle requirement.
if [[ ${GITHUB_REF_NAME:-} == "ansible-$major" && ( $profile == candidate || $profile/$major == deric/15 ) ]]; then
    # Compare edits to the branch packaging against the immutable controls.
    rm -rf "$work/ansible/packaging" "$work/ansible-core/packaging"
    git archive HEAD ansible-core/packaging ansible/packaging | tar -xf - -C "$work"
    git rev-parse HEAD >>"$output/logs/plan.txt"
elif [[ $profile == candidate ]]; then
    python3 - "$work" <<'PY'
from pathlib import Path
import sys
base = Path(sys.argv[1])
core = base / 'ansible-core/packaging/debian'
for file, old, new in [
    ('rules', '\noverride_dh_clean:\n\tdh_clean\n\trm -rf test\n', ''),
    ('source/options', 'extend-diff-ignore = "test"\n', ''),
    ('control', 'python3-resolvelib (>= 0.5.3)', 'python3-resolvelib (>= 0.8.0)'),
]:
    path = core / file
    text = path.read_text()
    if text.count(old) != 1:
        raise SystemExit(f'unexpected 14 packaging in {file}')
    path.write_text(text.replace(old, new))
PY
    # From Deric 15 a8bb4f4, ansible/packaging/debian/py3dist-overrides.
    cat > "$work/ansible/packaging/debian/py3dist-overrides" <<'OVERRIDES'
# GNU General Public License v3.0+ (see COPYING or https://www.gnu.org/licenses/gpl-3.0.txt)
# SPDX-License-Identifier: GPL-3.0-or-later
# SPDX-FileCopyrightText: Ansible Project, 2026

# Depend on the ansible-core versions this release asks for on PyPI, not on any version
ansible-core ansible-core; PEP440
OVERRIDES
fi

# Keep changelog and package contacts scoped to the personal fork.
sed -i -E '/^Uploaders:/d; s/^Maintainer:.*/Maintainer: Ompragash <21008429+Ompragash@users.noreply.github.com>/' "$work"/{ansible-core,ansible}/packaging/debian/control
sed -i "s/^export MAINTAINER=.*/export MAINTAINER='Ompragash <21008429+Ompragash@users.noreply.github.com>'/" "$work/.github/scripts/build.sh"

# Use the historical recipe up to source creation only. No signing config, upload,
# or recursive verification can run here. Pristine target builds are done below.
# Work from a disposable HOME. Pin exactly the two tagged docs files and the
# release sdist. Disable lintian for all profiles to compare packaging consistently.
python3 - "$work/.github/scripts/build.sh" >"$work/unsigned.sh" <<'PY'
import sys
from pathlib import Path
recipe = Path(sys.argv[1]).read_text().splitlines()
assert sum(line.startswith('  debuild ') for line in recipe) == 1
print('set -eo pipefail')
for line in recipe:
    if line.startswith(('export DEB_SIGN_PROGRAM=', 'export TARBALL_BASE_URL=')):
        continue
    if line.startswith('wget '):
        line = 'cp /fixture/source.tar.gz "${DEB_NAME}-${DEB_VERSION}.tar.gz"'
    if line.startswith('    wget '):
        target = 'debian/etc/ansible' if ' -P debian/etc/ansible ' in line else 'examples'
        line = f'mkdir -p {target} && cp /fixture/ansible.cfg /fixture/hosts {target}/'
    if line.startswith('  debuild '):
        print('  debuild --no-lintian -S -sa -us -uc')
        print('  cd - >/dev/null')
        print('  dcmd cp "${DIST}"/*_source.changes /unsigned/')
        print('done')
        break
    print(line)
PY
if grep -Eq 'dput|debsign|DEB_SIGN|LAUNCHPAD|wget|curl' "$work/unsigned.sh"; then
    fail "unsafe packaging script"
fi
bash -n "$work/unsigned.sh"
cp "$work/unsigned.sh" "$output/logs/unsigned.sh"
if [[ $major == 14 ]]; then
    core=2.21.7 bundle=14.7.0
    core_path=fa/20/53fea2e485ba90826c7bae400ce764a88c94fda06b756c599250e8d2e9d7
    core_hash=59befcde2782d45f69a47bee3d4451aa4d919be3fc83e97a4c4a334db62c6337
    bundle_path=0f/4b/6c90b420994bacbeadc5daca69ab6e77ca690a721065462e54f4b71709fe
    bundle_hash=453140c26ff1707185cf1ee10c568c3ef6deb84a0d76b4a06c8b31a156f38ce7
else
    core=2.22.1 bundle=15.1.0
    core_path=a0/ab/738458619153c2bd32a8d1c6da68530c1092151a3016f0879ea34998644a
    core_hash=6e6d1a811f23e811b3279ffc18d856a885647402f60d342276885ba9d5e70475
    bundle_path=b9/b2/68c7d61794180ea5970855605e076b1091a3755e34bdca58fc091464a6a8
    bundle_hash=17d608b6d4e6f6425f0cd1f53dd055fd24f2ea5928e405cf32dcf4b922902fbf
fi
fetch() {
    local url=$1 name=$2 digest=$3
    curl -fsSL --proto '=https' --retry 4 --max-time 300 "$url" -o "$work/$name"
    printf '%s  %s\n' "$digest" "$work/$name" | sha256sum --check -
    printf '%s  %s\n' "$digest" "$url" >>"$output/logs/inputs.sha256"
}
docs=https://raw.githubusercontent.com/ansible/ansible-documentation/v$core/examples
fetch "$docs/hosts" hosts da30330c67fc6473ed1e4d660896c1a4b12d7d2e0921f6125b08f23320c087e5
fetch "$docs/ansible.cfg" ansible.cfg b78823e900aa77e3e30949530a8fe14aaeec17377a6ab0d0b3df449c65a80d54
for image in $(printf '%s\n' "$builder" "$suite" | sort -u); do
    docker pull "ubuntu:$image"
    docker image inspect --format '{{index .RepoDigests 0}}' "ubuntu:$image" >>"$output/logs/plan.txt"
done
start_container() {
    docker run --detach --rm -e DEBIAN_FRONTEND=noninteractive -e LC_ALL=C.UTF-8 "ubuntu:$1" sleep infinity
}
src_id=$(start_container "$builder")
docker exec -i "$src_id" bash -e -o pipefail 2>&1 <<'PREP' | tee "$output/logs/prepare.log"
apt-get -o Acquire::Retries=4 -qq update
apt-get -o Acquire::Retries=4 -qq install --no-install-recommends -y build-essential debhelper devscripts dh-python distro-info gettext-base pybuild-plugin-pyproject python3 python3-pip python3-setuptools python3-venv ca-certificates fakeroot dpkg-dev patch xz-utils
mkdir -p /fixture /unsigned /root/work/ppa/ppa
python3 -V
PREP
docker cp "$work/unsigned.sh" "$src_id:/fixture/"
for item in ansible-core ansible; do
    docker cp "$work/$item" "$src_id:/root/work/ppa/ppa/"
done
docker cp "$work/hosts" "$src_id:/fixture/"
docker cp "$work/ansible.cfg" "$src_id:/fixture/"
for package in ansible-core ansible; do
    if [[ $package == ansible-core ]]; then
        version=$core path=$core_path digest=$core_hash
    else
        version=$bundle path=$bundle_path digest=$bundle_hash
    fi
    deb_version="$version-$revision~$suite"
    if [[ $builder == resolute ]]; then
        ubuntu_ver=26.04
        if [[ $suite == stonking ]]; then ubuntu_ver=26.10; fi
        deb_version="$version+pypi-$revision~ubuntu$ubuntu_ver"
    fi
    echo "Preparing $package $deb_version for $suite"
    fetch "https://files.pythonhosted.org/packages/$path/${package//-/_}-$version.tar.gz" source.tar.gz "$digest"
    docker cp "$work/source.tar.gz" "$src_id:/fixture/"
    log="$output/logs/$package-source.log"
    if ! docker exec -e HOME=/root -e DEB_NAME="$package" -e DEB_DIST="$suite" -e DEB_VERSION="$version" -e DEB_RELEASE="$revision" "$src_id" bash /fixture/unsigned.sh 2>&1 | tee "$log"; then
        if [[ $profile/$major/$package == upstream/15/ansible-core ]] && grep -Fq 'Ansible requires Python 3.13 or newer on the controller' "$log"; then
            echo "REPRODUCED 15 Python floor under the strict harness using the legacy 3.12 runner" | tee "$output/logs/negative-control.txt"
            exit 42
        fi
        fail "source creation failed for $package"
    fi
    dest="$output/source/$package"
    mkdir "$dest"
    docker cp "$src_id:/unsigned/." "$dest"
    docker exec "$src_id" bash -ec 'rm -f /unsigned/*'
    stem="${package}_$deb_version"
    changes="$dest/${stem}_source.changes"
    [[ -s $changes && -s "$dest/$stem.dsc" && -s "$dest/${stem}_source.buildinfo" ]] || fail "missing source files"
    grep -Fx "Source: $package" "$changes"
    grep -Fx "Version: $deb_version" "$changes"
    grep -Fx "Distribution: $suite" "$changes"
    grep -Fx 'Architecture: source' "$changes"
    # Require both manifests to cover exactly the exported payload and verify
    # every file before using the .dsc in a new build container.
    python3 - "$dest" "$stem" <<'PY'
from pathlib import Path
import hashlib
import sys
directory, stem = Path(sys.argv[1]), sys.argv[2]
files = {p.name for p in directory.iterdir() if p.is_file() and not p.is_symlink()}
if len(files) != len(list(directory.iterdir())):
    raise SystemExit('unexpected file type in source package')
for manifest in [stem + '_source.changes', stem + '.dsc']:
    checksums = (directory / manifest).read_text().split('\nChecksums-Sha256:\n', 1)[1]
    listed = set()
    for line in checksums.splitlines():
        if not line.startswith(' '):
            break
        digest, size, filename = line.split()
        if filename not in files or filename in listed:
            raise SystemExit(f'unexpected entry {filename}')
        listed.add(filename)
        data = (directory / filename).read_bytes()
        if len(data) != int(size) or hashlib.sha256(data).hexdigest() != digest:
            raise SystemExit(f'invalid checksum for {filename}')
    expected = files - {stem + '_source.changes'}
    if manifest.endswith('.dsc'):
        expected -= {manifest, stem + '_source.buildinfo'}
    if listed != expected:
        raise SystemExit(f'bad manifest {manifest}: {listed ^ expected}')
PY
    printf '%s  %s\n' "$digest" "$dest/${package}_${deb_version%-*}.orig.tar.gz" | sha256sum --check -

    # Build solely from the exported Debian source, without the source runner's
    # installed Python packages. Fetch distro build deps, then disconnect networking.
    bin_id=$(start_container "$suite")
    docker cp "$dest" "$bin_id:/source"
    docker exec -i "$bin_id" bash -e -o pipefail 2>&1 <<'DEPS' | tee "$output/logs/$package-build-dep.log"
apt-get -o Acquire::Retries=4 -qq update
apt-get -o Acquire::Retries=4 -qq install --no-install-recommends -y dpkg-dev build-essential fakeroot
dpkg-source --extract /source/*.dsc /build
apt-get -o Acquire::Retries=4 -qq build-dep --no-install-recommends -y /build
DEPS
    docker network disconnect bridge "$bin_id"
    docker exec -w /build "$bin_id" dpkg-buildpackage --build=binary --no-sign >"$output/logs/$package-binary.log" 2>&1 || {
        tail -100 "$output/logs/$package-binary.log"
        fail "binary build failed for $package"
    }
    deb="${stem}_all.deb"
    docker exec "$bin_id" dpkg-deb -f "/$deb" | tee "$output/logs/$package-control.txt"
    grep -Fx "Package: $package" "$output/logs/$package-control.txt"
    grep -Fx "Version: $deb_version" "$output/logs/$package-control.txt"
    docker cp "$bin_id:/$deb" "$output/binary/"
    docker rm -f "$bin_id" >/dev/null
    bin_id=""
done
(cd "$output"; sha256sum binary/*.deb source/*/* >SHA256SUMS)
echo "Unsigned packages built and checked for $profile $major $suite"
