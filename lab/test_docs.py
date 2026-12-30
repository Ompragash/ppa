"""Offline characterization of the source recipes' documentation failure handling.

Run python3 lab/test_docs.py -v. From a package job, pass the checked-out
file with --recipe packaging-src/.github/scripts/build.sh --commit <pinned SHA>.
Only fixed local Bash builtins are run. No recipe text is executed.
"""
import argparse
import ast
import hashlib
from pathlib import Path
import subprocess
import unittest

LAB = Path(__file__).resolve().parent
# Source files: https://github.com/<repo>/blob/<commit>/.github/scripts/build.sh
# Each record pins the repo, commit, full file SHA-256, first excerpt line and
# presence of the explicit exit guard. Revised 15 builds man pages in debian/rules.
PINS = {
    "upstream": ("ansible-community/ppa", "2a3e52590cf86a4d1548b288b75d4f5964aaa27d",
                 "06ecd198721675d470d5404dd3914afe032bad8a2a022c8c38f8afd6414706af", 60, False),
    "deric14": ("dericcrago/ppa", "7002df98812a15f7872574878ef4fe482cedb951",
                "35d6578bcdde99db1925951da359307ea8601e5ca2e2ee2b8c869cc43cc7f717", 60, True),
    "pr145": ("dericcrago/ppa", "47202b11351861b8266f961298d7b6b20eea25f4",
              "5cd5fca9746a13fb5dc43bbaad159293e115a46be9643a167ea377467ad2b2b2", 57, True),
    "deric15": ("dericcrago/ppa", "a8bb4f42e9971ed2c639dc28acf413d0814e86df",
                "9610784b71c33ac21888f71b1fa61935e444fba794099cc026e89cd6a873db1f", None, None),
}
COMMANDS = ("    pip install --requirement requirements.txt docutils",
            "    packaging/cli-doc/build.py man --output-dir docs/man/man1")


def verify_recipe(commit, data):
    matches = [v for v in PINS.values() if v[1] == commit]
    if len(matches) != 1 or hashlib.sha256(data).hexdigest() != matches[0][2]:
        raise ValueError("Unrecognized commit or differing build.sh contents")
    _, _, _, start, guarded = matches[0]
    lines = data.decode().splitlines()
    if start is None:
        if any(line.startswith(COMMANDS) for line in lines):
            raise ValueError("Revised 15 unexpectedly builds man pages during source preparation")
        return
    excerpt = [line + (" || exit" if guarded else "") for line in COMMANDS]
    if lines[start - 1:start + 1] != excerpt:
        raise ValueError("Documentation command excerpt changed")


# Stop at a marker representing the first command after the two probes.
# Reaching it does not imply a later successful package build or upload.
PROBE = r"""
set +e
if [[ $1 == strict ]]; then set -eo pipefail; fi
probe() { printf '%s\n' "$1"; return "$2"; }
if [[ $2 == guarded ]]; then
    probe pip "$3" || exit
    probe docs "$4" || exit
else
    probe pip "$3"
    probe docs "$4"
fi
printf '%s\n' continued
"""


def simulate(profile, pip=0, docs=0, strict=False):
    guarded = PINS[profile][4]
    if guarded is None:
        raise ValueError("No source documentation commands")
    result = subprocess.run(
        ["/bin/bash", "--noprofile", "--norc", "-c", PROBE, "fixture",
         "strict" if strict else "original", "guarded" if guarded else "plain",
         str(pip), str(docs)], env={"PATH": "/dev/null"}, check=False,
        capture_output=True, text=True, timeout=5,
    )
    if result.stderr:
        raise AssertionError(result.stderr)
    return result.returncode, result.stdout.splitlines()


class DocsTests(unittest.TestCase):
    def test_repository_and_commit_pins(self):
        tree = ast.parse((LAB / "matrix.py").read_text())
        pins, = [ast.literal_eval(n.value) for n in tree.body if isinstance(n, ast.Assign)
                 and isinstance(n.targets[0], ast.Name) and n.targets[0].id == "pins"]
        self.assertEqual(pins, {k: v[:2] for k, v in PINS.items()})

    def test_unverified_recipe_is_rejected(self):
        for commit in ("0" * 40, PINS["upstream"][1]):
            with self.assertRaises(ValueError):
                verify_recipe(commit, b"changed recipe")

    def test_success(self):
        for profile in ("upstream", "deric14", "pr145"):
            self.assertEqual(simulate(profile), (0, ["pip", "docs", "continued"]))

    def test_upstream_continues_after_failure(self):
        for pip, docs in ((31, 0), (0, 32), (31, 32)):
            self.assertEqual(simulate("upstream", pip, docs), (0, ["pip", "docs", "continued"]))

    def test_deric_propagates_first_failure(self):
        for profile in ("deric14", "pr145"):
            self.assertEqual(simulate(profile, 31, 32), (31, ["pip"]))
            self.assertEqual(simulate(profile, 0, 32), (32, ["pip", "docs"]))

    def test_harness_stops_even_for_legacy_recipe(self):
        for profile in ("upstream", "deric14", "pr145"):
            self.assertEqual(simulate(profile, 31, 0, strict=True), (31, ["pip"]))
            self.assertEqual(simulate(profile, 0, 32, strict=True), (32, ["pip", "docs"]))

    def test_revised_15_has_no_source_probe(self):
        with self.assertRaises(ValueError):
            simulate("deric15")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(add_help=False)
    parser.add_argument("--recipe", type=Path)
    parser.add_argument("--commit")
    options, extra = parser.parse_known_args()
    if (options.recipe is None) != (options.commit is None):
        parser.error("--recipe and --commit must be supplied together")
    if options.recipe is not None:
        verify_recipe(options.commit, options.recipe.read_bytes())
        print("Verified pinned build.sh and documentation commands", options.commit)
    unittest.main(argv=[__file__] + extra)
