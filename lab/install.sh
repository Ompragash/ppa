#!/usr/bin/env bash
# Run as root in a NEW ubuntu:<suite> container. Mount /debs read-only for local
# installs and optionally /prior read-only for a 14 -> 15 upgrade on Resolute.
set -Eeuo pipefail
trap 'echo "FAIL install line=$LINENO mode=${mode:-?} suite=${suite:-?} major=${major:-?}" >&2' ERR
die() { echo "FAIL $*" >&2; exit 1; }
step() { echo "== $*"; }
suite=${1:-}
major=${2:-}
mode=${3:-}
ppa=${4:-}
[[ $# -ge 3 && $# -le 4 ]] || die "usage: install.sh SUITE MAJOR {local,local-upgrade,apt,apt-default,apt-upgrade} [PPA]"
case "$suite/$major" in
    noble/14|resolute/14) core=2.21.7; bundle=14.7.0 ;;
    resolute/15|stonking/15) core=2.22.1; bundle=15.1.0 ;;
    *) die "unsupported suite or major" ;;
esac
case "$mode" in
    apt|apt-default|apt-upgrade)
        case "$ppa" in
            "testing-ansible-$major") ;;
            *) die "refusing PPA outside the personal test matrix" ;;
        esac ;;
    local|local-upgrade) [[ -z "$ppa" ]] || die "unexpected archive" ;;
    *) die "invalid mode" ;;
esac
[[ ${EXPECT_121:-0} =~ ^[01]$ ]] || die "EXPECT_121 must be 0 or 1"
[[ $EUID == 0 && ( -f /.dockerenv || -f /run/.containerenv ) ]] || die "use a fresh Ubuntu container"
source /etc/os-release
[[ "$ID/$VERSION_CODENAME" == "ubuntu/$suite" ]] || die "incorrect container image"
if grep -REqs 'ppa\.launchpad(content)?\.net' /etc/apt/sources.list*; then die "unexpected preconfigured PPA"; fi
export DEBIAN_FRONTEND=noninteractive LC_ALL=C.UTF-8
work=$(mktemp -d)
cd "$work"
trap 'rm -rf "$work"' EXIT
# Ubuntu's minimal Docker images otherwise discard the man pages.
rm -f /etc/dpkg/dpkg.cfg.d/excludes
apt_refresh() { apt-get -q -o APT::Update::Error-Mode=any update; }
install_debs() { apt-get -q -y --no-install-recommends install "$@"; }
version() { dpkg-query -W -f='${Version}' "$1"; }

check_version() {
    local value=$1 base=$2 suffix
    case "$value" in
        "$base"-*) suffix=${value#"$base"-}; [[ ${suffix#*~} == "$suite" ]] || die "wrong suite $value" ;;
        "$base"+pypi-*) suffix=${value#"$base"+pypi-}; [[ ${suffix#*~} == "ubuntu$VERSION_ID" ]] || die "wrong series $value" ;;
        *) die "unexpected version $value, wanted $base" ;;
    esac
    [[ ${suffix%%~*} =~ ^[1-9][0-9]*ppa$ ]] || die "unexpected Debian revision $value"
}

deb_path() {
    local dir=$1 pkg=$2 base=$3 matches=()
    mapfile -t matches < <(find "$dir" -type f -name "${pkg}_${base}*_all.deb")
    [[ ${#matches[@]} == 1 ]] || die "expected one $pkg $base deb under $dir"
    [[ $(dpkg-deb -f "${matches[0]}" Package) == "$pkg" ]] || die "unexpected package"
    check_version "$(dpkg-deb -f "${matches[0]}" Version)" "$base"
    echo "${matches[0]}"
}

add_personal_ppa() {
    install_debs ca-certificates gpg gpg-agent python3
    install -d -m 0755 /etc/apt/keyrings
    export GNUPGHOME="$work/gpg"
    mkdir -m 0700 "$GNUPGHOME"
    local fingerprint
    fingerprint=$(python3 - "$ppa" <<'PY'
import json, os, sys, urllib.request
from urllib.parse import urlencode
def get(url):
    headers = {"Accept": "application/json"} if url.startswith("https://api.launchpad.net/") else {}
    with urllib.request.urlopen(urllib.request.Request(url, headers=headers), timeout=60) as r:
        return r.read()
name = sys.argv[1]
archive = json.loads(get("https://api.launchpad.net/devel/~ompragash/+archive/ubuntu/" + name))
if archive["name"] != name or not archive["owner_link"].endswith("/~ompragash") or archive["status"] != "Active":
    sys.exit("Unexpected archive identity")
fp = archive.get("signing_key_fingerprint") or ""
if fp != "1A929F461DE3CCA93137140BE30AC6C1AA5B44F8" or os.environ.get("LP_FINGERPRINT", fp).upper() != fp:
    sys.exit("Missing or mismatched PPA signing fingerprint")
query = urlencode({"op": "get", "search": "0x" + fp, "exact": "on"})
with open("archive.asc", "wb") as out:
    out.write(get("https://keyserver.ubuntu.com/pks/lookup?" + query))
print(fp)
PY
)
    gpg --batch --import archive.asc
    [[ $(gpg --batch --with-colons --fingerprint "$fingerprint" | awk -F: '$1=="fpr" && !seen++ {print $10}') == "$fingerprint" ]] || die "wrong archive key"
    gpg --batch --export "$fingerprint" >/etc/apt/keyrings/ppa-lab.gpg
    printf 'deb [signed-by=/etc/apt/keyrings/ppa-lab.gpg] %s %s main\n' "$origin" "$suite" >/etc/apt/sources.list.d/ppa-lab.list
    apt_refresh
}

candidate() {
    local pkg=$1 base=$2 v
    v=$(apt-cache policy "$pkg" | awk '$1=="Candidate:" {print $2}')
    check_version "$v" "$base"
    apt-cache madison "$pkg" | awk -v v="$v" -v url="$origin" -v dist="$suite/main" '
        $3==v {sub(/\/$/,"",$5); if ($5==url && $6==dist) ok=1; else other=1}
        END {exit !(ok && !other)}' || die "candidate $pkg=$v absent or ambiguous for $origin/$suite"
    echo "$v"
}

step "Ubuntu $VERSION_ID / $(dpkg --print-architecture) / $mode / Ansible $major"
apt_refresh
if [[ $mode == *-upgrade ]]; then
    if [[ ${FROM_14:-0} == 1 ]]; then
        [[ "$suite/$major/$mode" == resolute/15/apt-upgrade ]] || die "invalid cross-major test"
        [[ $(version ansible-core) == "2.21.7-$DEB_RELEASE~resolute" ]] || die "incorrect starting core"
        [[ $(version ansible) == "14.7.0-$DEB_RELEASE~resolute" ]] || die "incorrect starting bundle"
    elif [[ -d /prior ]]; then
        [[ "$suite/$major" == resolute/15 ]] || die "prior branch upgrade requires Resolute 15"
        prior_core=$(deb_path /prior ansible-core 2.21.7)
        prior_ansible=$(deb_path /prior ansible 14.7.0)
        install_debs "$prior_core" "$prior_ansible"
    else
        step "Install Ubuntu archive baseline"
        install_debs ansible
    fi
    old_core=$(version ansible-core)
    old_bundle=$(version ansible)
    echo "Upgrade from ansible=$old_bundle ansible-core=$old_core"
    mkdir -p /etc/ansible
    echo '# ppa-lab-preserve' >>/etc/ansible/ansible.cfg
fi

if [[ $mode == apt* ]]; then
    origin="https://ppa.launchpadcontent.net/ompragash/$ppa/ubuntu"
    add_personal_ppa
    apt-cache policy ansible ansible-core
    cv=$(candidate ansible-core "$core")
    av=$(candidate ansible "$bundle")
    # Assert the normal user command selects both binaries before pinning them.
    options=(--no-install-recommends)
    if [[ $mode == apt-default ]]; then options=(); fi
    apt-get -s "${options[@]}" install ansible | tee apt-plan
    for spec in "ansible-core $cv" "ansible $av"; do
        awk -v name="${spec%% *}" -v ver="${spec#* }" '
            $1 == "Inst" && $2 == name {for (i=3; i<=NF; i++) if ($i == "(" ver) ok=1}
            END {exit !ok}' apt-plan || die "apt install ansible did not select $spec"
    done
    core_arg="ansible-core=$cv"
    bundle_arg="ansible=$av"
else
    core_arg=$(deb_path "${DEB_DIR:-/debs}" ansible-core "$core")
    bundle_arg=$(deb_path "${DEB_DIR:-/debs}" ansible "$bundle")
    cv=$(dpkg-deb -f "$core_arg" Version)
    av=$(dpkg-deb -f "$bundle_arg" Version)
fi
[[ $cv == "${DEB_CORE:-$cv}" && $av == "${DEB_ANSIBLE:-$av}" ]] || die "unexpected exact revision"
echo "Installing ansible-core=$cv ansible=$av"
if [[ $mode == *-upgrade ]]; then
    dpkg --compare-versions "$cv" gt "$old_core" || die "core is not an upgrade"
    dpkg --compare-versions "$av" gt "$old_bundle" || die "bundle is not an upgrade"
    apt-get -s --no-install-recommends install "$core_arg" "$bundle_arg"
    apt-get -y -q --no-install-recommends -o Dpkg::Options::=--force-confold install "$core_arg" "$bundle_arg"
    grep -Fqx '# ppa-lab-preserve' /etc/ansible/ansible.cfg
elif [[ $mode == apt-default ]]; then
    step "Install the bundle by name with normal recommendations"
    apt-get -y -q install ansible
else
    install_debs "$core_arg"
    [[ $(version ansible-core) == "$cv" ]]
    # dpkg knows about packages named by Replaces and Breaks even when absent.
    # Query the installation state explicitly, including on a pristine image.
    status=$(dpkg-query -W -f='${db:Status-Status}' ansible 2>/dev/null || true)
    echo "Bundle status after core installation: ${status:-absent}"
    case "$status" in
        ''|not-installed) ;;
        *) die "expected a core-only install, got ansible status $status" ;;
    esac
    ansible localhost -c local -m ansible.builtin.ping
    install_debs "$bundle_arg"
fi
[[ $(version ansible-core) == "$cv" && $(version ansible) == "$av" ]] || die "unexpected installed versions"
dpkg-query -W -f='${Package} ${Version} ${Status} ${Depends}\n' ansible-core ansible
dpkg-query -S /usr/bin/ansible | grep -F 'ansible-core:'
apt-get check
dpkg --audit | tee audit
[[ ! -s audit ]] || die "dpkg configuration incomplete"
ansible --version | tee core-version
grep -Fq "[core $core]" core-version
ansible-community --version | tee bundle-version
grep -Fq "$bundle" bundle-version
python3 - "$core" "$bundle" <<'PY'
from importlib.metadata import version, requires
from packaging.requirements import Requirement
import os, re, subprocess, sys

# dpkg compares Debian revisions and upstream versions differently to PEP 440.
depends = subprocess.check_output(["dpkg-query", "-W", "-f=${Depends}", "ansible"], text=True)
bounds = re.findall(r"(?:^|,)\s*ansible-core\s*\((<<|<=|=|>=|>>)\s*([^\s)]+)\)", depends)
def accepted(value):
    return all(subprocess.run(["dpkg", "--compare-versions", value, op, target]).returncode == 0
               for op, target in bounds)
lower, upper = {"2.21.7": ("2.21.6", "2.22.0"), "2.22.1": ("2.22.0", "2.23.0")}[sys.argv[1]]
print("Debian core constraints:", bounds)
if not bounds or accepted(lower) or accepted(upper):
    if os.getenv("REQUIRE_BOUNDS", "1") == "1":
        sys.exit("Bundle does not enforce its compatible core range")
    print("Historical packaging permits an incompatible core")

for pkg, expected in zip(("ansible-core","ansible"),sys.argv[1:]):
    if version(pkg) != expected:
        sys.exit(f"Wrong installed Python distribution: {pkg}")
    for text in requires(pkg) or ():
        req=Requirement(text)
        if req.marker and not req.marker.evaluate():
            continue
        got=version(req.name)
        print(f"{pkg} needs {req}: installed {got}")
        if got not in req.specifier:
            sys.exit(f"Unsatisfied dependency: {text}")
PY
step "Check bundled module, vault, man pages and local collection installation"
test -f /etc/ansible/hosts
test -f /etc/ansible/ansible.cfg
for tool in ansible ansible-{config,console,doc,galaxy,inventory,playbook,pull,vault}; do
    test -s "/usr/share/man/man1/$tool.1.gz"
    "$tool" --help >/dev/null
done
ansible-doc ansible.builtin.ping >/dev/null
ansible-inventory -i localhost, --list
printf 'value: ppa-ok\n' >vars.yml
printf 'lab-only\n' >password
ansible-vault encrypt --vault-password-file password vars.yml
cat >play.yml <<'YAML'
- hosts: localhost
  connection: local
  gather_facts: false
  vars_files: [vars.yml]
  tasks:
    - ansible.builtin.assert:
        that: value == "ppa-ok"
    - community.general.ini_file:
        path: "{{ playbook_dir }}/probe.ini"
        section: test
        option: value
        value: "{{ value }}"
        mode: '0600'
YAML
ansible-playbook -i localhost, --vault-password-file password play.yml
grep -Fq 'ppa-ok' probe.ini
ansible-galaxy collection init oplab.example
ansible-galaxy collection build oplab/example
ansible-galaxy collection install --offline -p "$work/collections" oplab-example-1.0.0.tar.gz
step "PPA #121 / ansible-test"
if ansible-test --version >cli-log 2>&1; then
    cat cli-log
    grep -Fq "$core" cli-log
    python3 -c 'import ansible_test._internal'
    cd "$work/collections/ansible_collections/oplab/example"
    mkdir -p plugins/modules
    printf 'print("ok")\n' >plugins/modules/probe.py
    ansible-test sanity --test compile --python "$(python3 -c 'import sys; print("%d.%d" % sys.version_info[:2])')" -v
    echo 'PASS #121 did not reproduce'
else
    cat cli-log
    grep -Fq "ModuleNotFoundError: No module named 'ansible_test'" cli-log || die "unexpected ansible-test failure"
    [[ ${EXPECT_121:-0} == 1 ]] || die "PPA #121 reproduced"
    echo 'XFAIL #121 reproduced: ansible_test module absent. Do not promote.'
fi
echo "Completed $mode $suite / $cv and $av"
