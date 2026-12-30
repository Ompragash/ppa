#!/usr/bin/env bash
# Run only in a fresh signing job. No code from the artifact is executed.
# Usage: bash release/upload.sh preflight | MAJOR SUITE PACKAGE OUT_DIR
set +x
set -euo pipefail
umask 077
die() { echo "Upload refused: $*" >&2; exit 1; }
[[ ${GITHUB_REPOSITORY:-} == Ompragash/ppa ]] || die "wrong repository"
readonly fingerprint=0E9F2F8824651DA71F180FBA8246B34005D3A58F
preflight=false
if [[ $# == 1 && $1 == preflight ]]; then
    preflight=true
else
    [[ $# == 4 ]] || die "expected major, suite, package, output"
    major=$1 suite=$2 package=$3 out=$4
    rev=${DEB_RELEASE:-1ppa}
    [[ $rev =~ ^[1-9][0-9]*ppa$ ]] || die "invalid revision"
    case "$major/$suite" in
        14/noble|14/resolute) archive=testing-ansible-14; suffix="-$rev~$suite" ;;
        15/resolute) archive=testing-ansible-15; suffix="+pypi-$rev~ubuntu26.04" ;;
        15/stonking) archive=testing-ansible-15; suffix="+pypi-$rev~ubuntu26.10" ;;
        *) die "invalid target" ;;
    esac
    case "$major/$package" in
        14/ansible-core) ver=2.21.7; sha=59befcde2782d45f69a47bee3d4451aa4d919be3fc83e97a4c4a334db62c6337 ;;
        14/ansible) ver=14.7.0; sha=453140c26ff1707185cf1ee10c568c3ef6deb84a0d76b4a06c8b31a156f38ce7 ;;
        15/ansible-core) ver=2.22.1; sha=6e6d1a811f23e811b3279ffc18d856a885647402f60d342276885ba9d5e70475 ;;
        15/ansible) ver=15.1.0; sha=17d608b6d4e6f6425f0cd1f53dd055fd24f2ea5928e405cf32dcf4b922902fbf ;;
        *) die "invalid package" ;;
    esac
    version="$ver$suffix"
    stem="${package}_$version"
    changes="${stem}_source.changes"
fi

# Keep secrets out of verifier, dput and other child environments.
key=${SIGNING_KEY:?missing SIGNING_KEY}
passphrase=${SIGNING_PASSPHRASE-}
unset SIGNING_KEY SIGNING_PASSPHRASE GPG_AGENT_INFO
tmp=$(mktemp -d /tmp/personal-ppa.XXXXXXXX)
export HOME="$tmp" GNUPGHOME="$tmp/gnupg" XDG_CONFIG_HOME="$tmp/.config"
cleanup() {
    gpgconf --kill gpg-agent >/dev/null 2>&1 || true
    rm -rf -- "$tmp"
}
trap cleanup EXIT
mkdir "$GNUPGHOME" "$tmp/payload" "$tmp/plain"

# Validate manifests twice. On the second pass, check the verified cleartext
# against the actual signed .dsc and .buildinfo bytes in the upload directory.
validate() {
    python3 -I - "$1" "$tmp/payload" "$tmp/plain" "$package" "$version" "$suite" "$sha" <<'PY'
from email.parser import Parser
from pathlib import Path
import hashlib, shutil, sys

source, payload, plain = map(Path, sys.argv[1:4])
package, version, suite, sha = sys.argv[4:]
stem = f'{package}_{version}'
orig = f'{stem.rsplit("-", 1)[0]}.orig.tar.gz'
debian = stem + '.debian.tar.xz'
changes, dsc, buildinfo = stem + '_source.changes', stem + '.dsc', stem + '_source.buildinfo'
expected = {orig, debian, changes, dsc, buildinfo}
def check(ok, label):
    if not ok:
        raise SystemExit('Upload refused: ' + label)
check(not source.is_symlink() and {p.name for p in source.iterdir()} == expected, 'artifact list')
for f in source.iterdir():
    check(f.is_file() and not f.is_symlink() and f.stat().st_nlink == 1, 'file type')
    if source != payload:
        shutil.copyfile(f, payload / f.name)
check(hashlib.sha256((payload / orig).read_bytes()).hexdigest() == sha, 'original source digest')
for name, needed in [(changes, {orig, debian, dsc, buildinfo}), (dsc, {orig, debian}), (buildinfo, set())]:
    text = ((payload if source != payload else plain) / name).read_text()
    doc = Parser().parsestr(text)
    check(not doc.defects and not doc.get_payload(), 'malformed manifest')
    check(len(doc.keys()) == len({k.lower() for k in doc.keys()}), 'duplicate header')
    check(doc['Source'] == package and doc['Version'] == version, 'package identity')
    if name == changes:
        check(doc['Distribution'] == suite and doc['Architecture'] == 'source', 'suite or architecture')
    if not needed:
        continue
    for field, algo in [('Files', 'md5'), ('Checksums-Sha1', 'sha1'), ('Checksums-Sha256', 'sha256')]:
        seen = set()
        for line in doc.get(field, '').strip().splitlines():
            row = line.split()
            check(len(row) == (5 if field == 'Files' and name == changes else 3), 'checksum record')
            filename = row[-1]
            check(filename in needed and filename not in seen, 'payload member')
            seen.add(filename)
            f = payload / filename
            check(str(f.stat().st_size) == row[1], 'size')
            with f.open('rb') as stream:
                digest = hashlib.new(algo)
                for block in iter(lambda: stream.read(1024 * 1024), b''):
                    digest.update(block)
                check(digest.hexdigest() == row[0], 'manifest checksum')
        check(seen == needed, 'missing checksum')
PY
}
if ! "$preflight"; then validate "$out/source/$package"; fi

printf '%s\n' "$passphrase" >"$tmp/pass"
unset passphrase
gpg_flags=(--batch --no-tty --pinentry-mode loopback --passphrase-file "$tmp/pass")
printf '%s\n' "$key" | gpg "${gpg_flags[@]}" --import >/dev/null 2>&1 || die "key import failed"
unset key
actual=$(gpg --batch --with-colons --list-secret-keys | awk -F: '$1=="sec"{p=1} $1=="fpr"&&p{print $10;p=0}')
[[ $actual == "$fingerprint" ]] || die "wrong primary signing key"
verify() {
    gpg --batch --no-auto-key-retrieve --status-fd=1 --output "$tmp/plain/$1" --decrypt "$1" |
        awk -v key="$fingerprint" '$2=="VALIDSIG"{n++; ok=($3==key || $NF==key)} END{exit !(n==1 && ok)}'
}
cd "$tmp/payload"
if "$preflight"; then
    printf 'Personal PPA credentials preflight\n' | gpg "${gpg_flags[@]}" -u "$fingerprint" --output check.asc --clearsign
    verify check.asc
    echo 'Pinned signing identity verified. No upload attempted.'
    exit 0
fi

debsign -k"$fingerprint" -p"gpg --batch --no-tty --pinentry-mode loopback --passphrase-file $tmp/pass" "$changes"
for manifest in "$stem.dsc" "${stem}_source.buildinfo" "$changes"; do verify "$manifest"; done
validate "$tmp/payload"
gpgconf --kill gpg-agent
rm -f "$tmp/pass"
# Only the public key is needed for dput's own signature check.
mkdir "$tmp/public"
gpg --batch --export "$fingerprint" | gpg --homedir "$tmp/public" --batch --import
export GNUPGHOME="$tmp/public"
cat >"$HOME/.dput.cf" <<CFG
[ompragash-personal-only]
fqdn = ppa.launchpad.net
method = ftp
incoming = ~ompragash/ubuntu/$archive/
login = anonymous
allow_unsigned_uploads = 0
allowed_distributions = ^${suite}$
CFG
echo "Verified $stem for ~ompragash/ubuntu/$archive ($suite)"
for attempt in 1 2 3 4 5 6; do
    if dput ompragash-personal-only "$changes" 2>&1 | tee "$tmp/transfer.log"; then
        echo 'Transferred. Confirm Launchpad acceptance and binary publication separately.'
        exit 0
    fi
    [[ $attempt -lt 6 ]] && grep -q '550 Requested action not taken' "$tmp/transfer.log" || die "transfer failed"
    sleep $((5 * attempt))
done
