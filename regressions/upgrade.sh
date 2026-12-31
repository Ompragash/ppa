#!/usr/bin/env bash
# Use only a clean ubuntu:22.04 container, once for each isolated file repository.
set -Eeuo pipefail
mode=$1
[[ -f /.dockerenv && ( $mode == original || $mode == candidate ) ]]
source /etc/os-release
[[ $VERSION_CODENAME == jammy && $ID == ubuntu ]]
export DEBIAN_FRONTEND=noninteractive LC_ALL=C.UTF-8
base=2.10.7+merged+base+2.10.8+dfsg-1
core=2.16.5-1ppa~jammy
bundle=9.3.0-1ppa~jammy
aptget() { apt-get -o Acquire::Retries=4 -o APT::Update::Error-Mode=any "$@"; }
aptget -qq update
aptget -qq -y --no-install-recommends install "ansible=$base"
dpkg-query -S /usr/bin/ansible | grep -Fx 'ansible: /usr/bin/ansible'
dpkg-query -W ansible
printf 'deb [signed-by=/local/test.gpg] file:/local/%s ./\n' "$mode" >/etc/apt/sources.list.d/lab.list
aptget -qq update
apt-cache policy ansible ansible-core
aptget --with-new-pkgs --no-install-recommends -s upgrade | tee /tmp/plan
grep '^Inst ansible-core ' /tmp/plan | grep -F "($core "
grep '^Inst ansible ' /tmp/plan | grep -F "($bundle "
if grep -q '^Remv ' /tmp/plan; then echo 'Unexpected removal'; exit 1; fi
status=0
aptget -y --with-new-pkgs --no-install-recommends -o Dpkg::Options::=--force-confold upgrade >/tmp/log 2>&1 || status=$?
tail -60 /tmp/log
if [[ $mode == original ]]; then
    [[ $status == 100 ]]
    grep -F "trying to overwrite '/usr/bin/ansible', which is also in package ansible $base" /tmp/log
    echo 'XFAIL #85 reproduced with the original package relationships'
else
    [[ $status == 0 ]]
    dpkg-query -W ansible ansible-core
    [[ $(dpkg-query -W -f='${Version}' ansible) == "$bundle" ]]
    [[ $(dpkg-query -W -f='${Version}' ansible-core) == "$core" ]]
    [[ $(dpkg-query -S /usr/bin/ansible) == 'ansible-core: /usr/bin/ansible' ]]
    aptget check
    dpkg --audit | tee /tmp/audit
    test ! -s /tmp/audit
    ansible --version | grep -F '[core 2.16.5]'
    ansible localhost -c local -m ansible.builtin.ping
    echo 'PASS #85 candidate transferred ownership without a prior uninstall'
fi
