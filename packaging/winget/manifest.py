#!/usr/bin/env python3
"""Writes and checks the winget manifests of a Lorenz release.

    manifest.py render --version 1.2.6 --sha256 HEX --out DIR
    manifest.py check DIR --version 1.2.6 [--sha256 HEX]
    manifest.py selftest

`render` fills the three templates next to this file (the manifests as the
winget-pkgs moderators last accepted them) with the version, the installer
checksum, and the date and notes of the version's CHANGELOG.md entry, then
checks the result. `check` refuses a manifest set that the winget-pkgs
validation or its moderators have sent back before; each rule below names what
happened. `selftest` proves that the rules catch those cases.

Needs jsonschema and PyYAML (requirements.txt) and network access to the
schemas published by Microsoft.
"""
import argparse
import json
import re
import sys
import tempfile
import urllib.request
from pathlib import Path

import yaml
from jsonschema import Draft7Validator

# The manifest schema the moderators expect is the latest one: 1.10.0 passed the
# automatic validation of 1.2.4 and was sent back in review. Raise it when
# winget-cli publishes a newer one (submit.sh warns about it).
SCHEMA = "1.28.0"
IDENTIFIER = "ChaosTic.Lorenz"
LOCALE = "en-US"
REPOSITORY = "https://github.com/Chaos-Tic/Lorenz"
HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent
# File name -> manifest type, as spelled in the schema address.
FILES = {
    f"{IDENTIFIER}.yaml": "version",
    f"{IDENTIFIER}.installer.yaml": "installer",
    f"{IDENTIFIER}.locale.{LOCALE}.yaml": "defaultLocale",
}


class Loader(yaml.SafeLoader):
    """YAML as winget reads it: a date stays the text that was written."""


Loader.yaml_implicit_resolvers = {
    first: [(tag, pattern) for tag, pattern in resolvers if tag != "tag:yaml.org,2002:timestamp"]
    for first, resolvers in yaml.SafeLoader.yaml_implicit_resolvers.items()
}


def changelog_entry(version):
    """The date and the text of a version in CHANGELOG.md."""
    text = (ROOT / "CHANGELOG.md").read_text(encoding="utf-8")
    entry = re.search(
        rf"^## {re.escape(version)} — (\d{{4}}-\d{{2}}-\d{{2}})\n(.*?)(?=^## |\Z)",
        text,
        re.MULTILINE | re.DOTALL,
    )
    if not entry:
        sys.exit(f"CHANGELOG.md has no '## {version} — YYYY-MM-DD' entry")
    notes = "\n".join(line.rstrip() for line in entry.group(2).strip().splitlines())
    if not notes:
        sys.exit(f"CHANGELOG.md says nothing about {version}")
    return entry.group(1), notes


def render(version, sha256, out):
    date, notes = changelog_entry(version)
    values = {
        "@SCHEMA@": SCHEMA,
        "@VERSION@": version,
        "@SHA256@": sha256.upper(),
        "@DATE@": date,
        "@RELEASE_NOTES@": "\n".join(f"  {line}" if line else "" for line in notes.splitlines()),
    }
    out.mkdir(parents=True, exist_ok=True)
    for name in FILES:
        text = (HERE / f"{name}.in").read_text(encoding="utf-8")
        for placeholder, value in values.items():
            text = text.replace(placeholder, value)
        (out / name).write_text(text, encoding="utf-8", newline="\n")


def load_schema(kind, cache={}):
    if kind not in cache:
        address = f"https://aka.ms/winget-manifest.{kind}.{SCHEMA}.schema.json"
        try:
            with urllib.request.urlopen(address, timeout=60) as response:
                cache[kind] = json.load(response)
        except (OSError, ValueError) as error:
            sys.exit(f"cannot read the schema {address}: {error}")
    return cache[kind]


def walk(node):
    """Every mapping of a document, nested ones included."""
    if isinstance(node, dict):
        yield node
        for value in node.values():
            yield from walk(value)
    elif isinstance(node, list):
        for value in node:
            yield from walk(value)


def strings(node):
    if isinstance(node, str):
        yield node
    elif isinstance(node, dict):
        for value in node.values():
            yield from strings(value)
    elif isinstance(node, list):
        for value in node:
            yield from strings(value)


def heading_anchors(markdown):
    """The anchors GitHub gives to the headings of a Markdown file."""
    anchors = set()
    for title in re.findall(r"^#{1,6} +(.+?)\s*$", markdown, re.MULTILINE):
        anchors.add(re.sub(r"[^\w\- ]", "", title.lower()).replace(" ", "-"))
    return anchors


def check(folder, version, sha256=None):
    """The list of problems of a manifest set; empty when it can be submitted."""
    problems = []
    found = sorted(path.name for path in folder.iterdir())
    if found != sorted(FILES):
        return [f"expected exactly {sorted(FILES)}, found {found}"]
    documents = {}
    for name, kind in FILES.items():
        text = (folder / name).read_text(encoding="utf-8")
        try:
            document = yaml.load(text, Loader=Loader)
        except yaml.YAMLError as error:
            problems.append(f"{name}: not valid YAML: {error}")
            continue
        if not isinstance(document, dict):
            problems.append(f"{name}: not a YAML mapping")
            continue
        documents[kind] = document

        def problem(message, name=name):
            problems.append(f"{name}: {message}")

        # The moderators ask for the latest schema, in both places.
        header = f"# yaml-language-server: $schema=https://aka.ms/winget-manifest.{kind}.{SCHEMA}.schema.json"
        if header not in text.splitlines()[:3]:
            problem(f"the schema comment must be '{header}'")
        if document.get("ManifestVersion") != SCHEMA:
            problem(f"ManifestVersion is {document.get('ManifestVersion')!r}, expected {SCHEMA}")
        if document.get("ManifestType") != kind:
            problem(f"ManifestType is {document.get('ManifestType')!r}, expected {kind}")
        if document.get("PackageIdentifier") != IDENTIFIER:
            problem(f"PackageIdentifier is {document.get('PackageIdentifier')!r}")
        # Unquoted, a version such as 1.10 would be read as the number 1.1.
        if document.get("PackageVersion") != version:
            problem(f"PackageVersion is {document.get('PackageVersion')!r}, expected '{version}'")
        # The schemas let unknown fields through; winget's own validation does not.
        for field in sorted(set(document) - set(load_schema(kind)["properties"])):
            problem(f"schema {SCHEMA}: no field is named {field}")
        for error in sorted(Draft7Validator(load_schema(kind)).iter_errors(document), key=str):
            where = "/".join(str(part) for part in error.absolute_path) or "(top level)"
            problem(f"schema {SCHEMA}: {where}: {error.message}")
        # 1.2.5 was first submitted with license and privacy links to v1.2.4.
        for value in strings(document):
            for tag in re.findall(
                rf"{re.escape(REPOSITORY)}/(?:blob|tree|raw|releases/tag|releases/download)/([^/#?\s]+)",
                value,
                re.IGNORECASE,
            ):
                if tag != f"v{version}":
                    problem(f"'{value}' points to {tag}, not to v{version}")
        for mapping in walk(document):
            # "This manifest uses the same values for DisplayVersion and
            # PackageVersion. [...] the DisplayVersion should be removed."
            if "DisplayVersion" in mapping and str(mapping["DisplayVersion"]) == version:
                problem("DisplayVersion repeats PackageVersion: remove it")
            # The installer ships the Visual C++ runtime since 1.2.4.
            if str(mapping.get("PackageIdentifier", "")).startswith("Microsoft.VCRedist"):
                problem(f"depends on {mapping['PackageIdentifier']}, which the installer ships itself")

    installer = documents.get("installer", {})
    locale = documents.get("defaultLocale", {})
    if documents.get("version", {}).get("DefaultLocale") != locale.get("PackageLocale"):
        problems.append("DefaultLocale of the version manifest is not the locale manifest's PackageLocale")

    # Windows recognises an update by the Inno Setup AppId, which never changes.
    app_id = re.search(r"^AppId=\{(\{[0-9A-Fa-f-]+\})\s*$", (ROOT / "packaging/windows/lorenz.iss").read_text(encoding="utf-8"), re.MULTILINE)
    product_code = f"{app_id.group(1)}_is1" if app_id else None
    codes = {mapping["ProductCode"] for mapping in walk(installer) if "ProductCode" in mapping}
    if installer and codes != {product_code}:
        problems.append(f"ProductCode is {sorted(codes)}, lorenz.iss gives {product_code}")
    for entry in installer.get("Installers") or []:
        if f"/releases/download/v{version}/" not in str(entry.get("InstallerUrl")):
            problems.append(f"InstallerUrl {entry.get('InstallerUrl')!r} is not a file of the v{version} release")
        if sha256 and str(entry.get("InstallerSha256")).upper() != sha256.upper():
            problems.append(f"InstallerSha256 is {entry.get('InstallerSha256')}, the installer gives {sha256.upper()}")

    # A privacy link is required of an application that keeps data on the
    # computer; it points to a heading of the README, which must still exist.
    if locale:
        privacy = str(locale.get("PrivacyUrl", ""))
        if not privacy:
            problems.append("PrivacyUrl is missing")
        elif "/README.md#" in privacy:
            anchor = privacy.split("#", 1)[1]
            if anchor not in heading_anchors((ROOT / "README.md").read_text(encoding="utf-8")):
                problems.append(f"PrivacyUrl points to #{anchor}, which is not a heading of README.md")
        if not locale.get("LicenseUrl"):
            problems.append("LicenseUrl is missing")
        elif str(locale["LicenseUrl"]).endswith("/LICENSE") and not (ROOT / "LICENSE").is_file():
            problems.append("LicenseUrl points to LICENSE, which is not in the repository")
    return problems


def report(problems, folder):
    for problem in problems:
        print(f"::error::winget manifest: {problem}")
    if problems:
        sys.exit(f"{len(problems)} problem(s) in {folder}: nothing may be submitted")
    print(f"{folder}: the manifests follow schema {SCHEMA} and the submission rules")


def selftest():
    """Each manifest that was sent back must be refused, and a clean one accepted."""
    version = re.search(r'^version = "(.+)"$', (ROOT / "Cargo.toml").read_text(encoding="utf-8"), re.MULTILINE).group(1)
    sha256 = "0123456789ABCDEF" * 4
    installer = f"{IDENTIFIER}.installer.yaml"
    locale = f"{IDENTIFIER}.locale.{LOCALE}.yaml"
    failures = []

    def expect(name, problems, *wanted):
        missing = [text for text in wanted if not any(text in problem for problem in problems)]
        if missing or (not wanted and problems):
            failures.append(f"{name}: wanted {list(wanted)}, got {problems}")
        print(f"{'FAIL' if failures and failures[-1].startswith(name) else 'ok  '} {name}")

    def changed(name, file, old, new, *wanted):
        with tempfile.TemporaryDirectory() as work:
            render(version, sha256, Path(work))
            path = Path(work) / file
            text = path.read_text(encoding="utf-8")
            assert old in text, f"{name}: '{old}' is not in {file}"
            path.write_text(text.replace(old, new), encoding="utf-8")
            expect(name, check(Path(work), version, sha256), *wanted)

    with tempfile.TemporaryDirectory() as work:
        render(version, sha256, Path(work))
        expect(f"the manifests of {version} written from the templates are accepted", check(Path(work), version, sha256))
    # What Komac 2.17.1 submitted for 1.2.5, before three corrections by hand.
    expect(
        "the first submission of 1.2.5 is refused",
        check(HERE / "tests/komac-1.2.5", "1.2.5"),
        "ManifestVersion is '1.12.0'",
        "the schema comment must be",
        "blob/v1.2.4/README.md#privacy' points to v1.2.4",
        "blob/v1.2.4/LICENSE' points to v1.2.4",
        "DisplayVersion repeats PackageVersion",
    )
    changed("an older schema", installer, f"ManifestVersion: {SCHEMA}", "ManifestVersion: 1.10.0", "ManifestVersion is '1.10.0'")
    changed("an older schema comment", locale, f"defaultLocale.{SCHEMA}.schema", "defaultLocale.1.10.0.schema", "the schema comment must be")
    changed(
        "a Visual C++ runtime dependency",
        installer,
        "ManifestType: installer",
        "Dependencies:\n  PackageDependencies:\n  - PackageIdentifier: Microsoft.VCRedist.2015+.x64\nManifestType: installer",
        "depends on Microsoft.VCRedist.2015+.x64",
    )
    changed("no privacy link", locale, f"PrivacyUrl: {REPOSITORY}/blob/v{version}/README.md#privacy\n", "", "PrivacyUrl is missing")
    changed("a privacy link to a heading that is gone", locale, "README.md#privacy", "README.md#private-life", "not a heading of README.md")
    changed("a release notes link to another version", locale, f"releases/tag/v{version}", "releases/tag/v0.0.1", "points to v0.0.1")
    changed("an installer of another release", installer, f"download/v{version}/", "download/v0.0.1/", "is not a file of the v")
    changed("another checksum", installer, sha256, "F" * 64, "InstallerSha256 is")
    changed("a checksum that is not SHA-256", installer, sha256, "ABC", "schema")
    changed("another product code", installer, "{3EA054E1-", "{00000000-", "ProductCode is")
    changed("a field winget does not know", installer, "Scope: user", "Scope: user\nColour: blue", "no field is named Colour")
    changed("a missing required field", locale, "License: GPL-3.0-or-later\n", "", "'License' is a required property")
    changed("a version read as a number", f"{IDENTIFIER}.yaml", f"PackageVersion: {version}", "PackageVersion: 1.2", "PackageVersion is 1.2")
    if failures:
        sys.exit("\n".join(failures))
    print("the checks catch every case")


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    commands = parser.add_subparsers(dest="command", required=True)
    for name in ("render", "check"):
        command = commands.add_parser(name)
        command.add_argument("folder" if name == "check" else "--out", type=Path, **({} if name == "check" else {"required": True}))
        command.add_argument("--version", required=True)
        command.add_argument("--sha256", required=name == "render")
    commands.add_parser("selftest")
    arguments = parser.parse_args()
    if arguments.command == "selftest":
        selftest()
    elif arguments.command == "render":
        render(arguments.version, arguments.sha256, arguments.out)
        report(check(arguments.out, arguments.version, arguments.sha256), arguments.out)
    else:
        report(check(arguments.folder, arguments.version, arguments.sha256), arguments.folder)


if __name__ == "__main__":
    main()
