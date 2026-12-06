"""Validate release metadata without evaluating package source."""
import argparse
import pathlib
import re
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
SEMVER = re.compile(r"(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)")

def metadata(info, changelog):
    def field(name):
        values = re.findall(r'^\(define ' + name + r' "([^"\n]+)"\)\s*$', info, re.M)
        if len(values) != 1:
            raise ValueError("expected exactly one " + name + " definition")
        return values[0]

    version = field("release-version")
    match = SEMVER.fullmatch(version)
    if not match:
        raise ValueError("release-version must be canonical MAJOR.MINOR.PATCH")
    expected = ".".join(match.groups()[:2]) if match[3] == "0" else version
    if field("version") != expected:
        raise ValueError("Racket package version disagrees with release-version")
    sections = re.split(r"^## (.+)\s*$", changelog, flags=re.M)
    notes = [sections[i + 1].strip() for i in range(1, len(sections), 2)
             if sections[i].strip() == expected]
    if len(notes) != 1 or not notes[0]:
        raise ValueError("expected one nonempty version section in CHANGELOG.md")
    return version, notes[0] + "\n"

class MetadataTests(unittest.TestCase):
    def valid(self, package="0.2", release="0.2.0", section="0.2"):
        return (f'(define version "{package}")\n(define release-version "{release}")\n',
                f"# Changelog\n\n## Unreleased\n\n## {section}\n\n- Change\n\n## 0.1\n\n- Old\n")

    def test_release(self):
        self.assertEqual(metadata(*self.valid()), ("0.2.0", "- Change\n"))
        self.assertEqual(metadata(*self.valid("0.2.1", "0.2.1", "0.2.1"))[0], "0.2.1")

    def test_mismatch(self):
        for values in [self.valid("0.2.0"), self.valid(release="00.2.0"),
                       self.valid(section="other"), self.valid(release="0.2.0-rc.1")]:
            with self.subTest(values=values), self.assertRaises(ValueError):
                metadata(*values)

    def test_duplicate_or_empty(self):
        info, notes = self.valid()
        for pair in [(info + '(define version "0.2")\n', notes),
                     (info, notes + "\n## 0.2\n\n- Duplicate\n"),
                     (info, notes.replace("- Change", ""))]:
            with self.subTest(pair=pair), self.assertRaises(ValueError):
                metadata(*pair)

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--test", action="store_true")
    parser.add_argument("--outputs", type=pathlib.Path)
    parser.add_argument("--notes", type=pathlib.Path)
    args = parser.parse_args()
    if args.test:
        suite = unittest.defaultTestLoader.loadTestsFromTestCase(MetadataTests)
        return 0 if unittest.TextTestRunner(verbosity=2).run(suite).wasSuccessful() else 1
    version, notes = metadata((ROOT / "info.rkt").read_text(encoding="utf-8"),
                              (ROOT / "CHANGELOG.md").read_text(encoding="utf-8"))
    if args.outputs:
        with args.outputs.open("a", encoding="utf-8") as out:
            out.write(f"version={version}\ntag=v{version}\n")
    if args.notes:
        args.notes.write_text(notes, encoding="utf-8")
    print(f"Validated Waybill {version}")
    return 0

if __name__ == "__main__":
    raise SystemExit(main())
