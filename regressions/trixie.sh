#!/usr/bin/env bash
# Debian compatibility experiment. No Ubuntu base repository or official PPA is used.
set -Eeuo pipefail
[[ -f /.dockerenv ]]
source /etc/os-release
[[ $ID == debian && $VERSION_CODENAME == trixie ]]
major=$1
suite=$2
case "$major/$suite" in
    14/noble) core=2.21.7-1ppa~noble; bundle=14.7.0-1ppa~noble ;;
    15/resolute) core=2.22.1+pypi-1ppa~ubuntu26.04; bundle=15.1.0+pypi-1ppa~ubuntu26.04 ;;
    *) exit 2 ;;
esac
export DEBIAN_FRONTEND=noninteractive LC_ALL=C.UTF-8
update() { apt-get -o Acquire::Retries=3 -o APT::Update::Error-Mode=any update; }
update
apt-get -o Acquire::Retries=3 install --no-install-recommends -y -qq ca-certificates curl gpg sq
dpkg-query -W apt sq sqv debian-archive-keyring
work=$(mktemp -d)
cd "$work"
export GNUPGHOME="$work/gnupg"
mkdir -m 0700 "$GNUPGHOME"
personal=1A929F461DE3CCA93137140BE30AC6C1AA5B44F8
reported=6125E2A8C77F2818FB7BD15B93C4A3FD7BB9C367
for fp in "$personal" "$reported"; do
    curl --retry 4 --max-time 90 -fsS "https://keyserver.ubuntu.com/pks/lookup?op=get&search=0x$fp&exact=on" -o "$fp.asc"
    actual=$(gpg --batch --show-keys --with-colons "$fp.asc" | awk -F: '$1=="pub"{want=1} $1=="fpr" && want{print $10; want=0}')
    [[ $actual == "$fp" ]]
    echo "Public certificate $fp"
    sq inspect "$fp.asc"
    if sq cert lint --cert-file "$fp.asc"; then
        echo "Certificate lint clean $fp"
    else
        echo "Certificate lint reported issues for $fp"
        [[ $fp == "$reported" ]]
    fi
done

# Keep the reported public certificate out of all APT keyrings.
install -d -m 0755 /etc/apt/keyrings
install -m 0644 "$personal.asc" /etc/apt/keyrings/ppa-lab.asc
uri=https://ppa.launchpadcontent.net/ompragash/testing-ansible-$major/ubuntu
write_source() {
    cat >/etc/apt/sources.list.d/lab.sources <<EOF
Types: deb
URIs: $uri
Suites: $suite
Components: main
Signed-By: $1
EOF
}
# No cached personal indexes exist. Verify rejection with an unrelated keyring first.
write_source /usr/share/keyrings/debian-archive-keyring.gpg
if update >/tmp/negative 2>&1; then
    cat /tmp/negative
    echo 'Unexpectedly trusted an unrelated keyring'
    exit 1
fi
cat /tmp/negative
grep -Fi "$uri" /tmp/negative
grep -Ei 'Missing key|NO_PUBKEY|public key is not available' /tmp/negative
echo 'PASS unrelated key rejected'
write_source /etc/apt/keyrings/ppa-lab.asc
update
apt --audit -o APT::Update::Error-Mode=any update 2>&1 | tee /tmp/update-audit
if grep -Ei 'OpenPGP signature verification failed|Policy will reject|not bound|Missing key|NO_PUBKEY' /tmp/update-audit; then exit 1; fi
echo 'PASS signed update with scoped personal key'
apt-cache policy ansible ansible-core
for pkg in ansible ansible-core; do
    expected=$bundle
    if [[ $pkg == ansible-core ]]; then expected=$core; fi
    [[ $(apt-cache policy "$pkg" | awk '$1=="Candidate:"{print $2}') == "$expected" ]]
    apt-cache madison "$pkg" | awk -v v="$expected" -v u="$uri" -v s="$suite/main" '
        $3==v {sub(/\/$/,"",$5); if ($5==u && $6==s) ok=1; else other=1}
        END {exit !(ok && !other)}'
done
apt-get -s install ansible | tee /tmp/plan
grep '^Inst ansible-core ' /tmp/plan | grep -F "($core "
grep '^Inst ansible ' /tmp/plan | grep -F "($bundle "
apt-get -o Acquire::Retries=3 -y -qq install ansible
dpkg-query -W ansible ansible-core
[[ $(dpkg-query -W -f='${Version}' ansible) == "$bundle" ]]
[[ $(dpkg-query -W -f='${Version}' ansible-core) == "$core" ]]
apt-get check
dpkg --audit | tee /tmp/dpkg-audit
test ! -s /tmp/dpkg-audit
ansible --version
ansible-community --version
ansible-test --version
python3 -c 'import ansible_test._internal'
ansible localhost -c local -m ansible.builtin.ping
echo "PASS Debian 13 amd64 / $major from $suite"
