#!/usr/bin/env python3
"""Builds a signed Orbit PC Companion release: the zip, the manifest and its Ed25519 signature.

    python3 tools/sign_release.py                      # version from AGENT_VERSION
    python3 tools/sign_release.py --version 4.7.0 --out output/release-4.7.0

Writes into --out (default output/release-<version>, gitignored):
- Orbit-Windows-Agent-<version>.zip   every git-tracked top-level agent file the updater installs
- orbit-update-manifest.json          {"format", "product", "version", "files": {name: sha256}}
- orbit-update-manifest.json.sig      base64 Ed25519 signature of the manifest's exact bytes

Upload all three to the GitHub release tagged pc-v<version> (tick "pre-release" for a beta). The
private key stays in ~/.orbit-signing/orbit-update-ed25519.pem (chmod 600, never in the repo);
the matching public key is UPDATE_SIGNING_KEYS in Orbit-Windows-Agent/orbit_updater.py. The script
refuses to sign when the version differs from AGENT_VERSION, when the agent folder has uncommitted
changes (use --allow-dirty only for a dry run), or when the key is not one the agent trusts.
"""
import argparse
import base64
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import zipfile

REPO = Path(__file__).resolve().parent.parent
AGENT_DIR = REPO / "Orbit-Windows-Agent"
DEFAULT_KEY = Path.home() / ".orbit-signing" / "orbit-update-ed25519.pem"


def load_updater(agent_dir):
    sys.path.insert(0, str(agent_dir))
    try:
        import orbit_updater
    finally:
        sys.path.pop(0)
    return orbit_updater


def tracked_files(agent_dir):
    """Top-level files git tracks in the agent folder (falls back to the folder listing outside git)."""
    try:
        listing = subprocess.run(["git", "ls-files", "-z", "--", "."], cwd=agent_dir, check=True,
                                 capture_output=True).stdout.decode("utf-8").split("\0")
        names = [name for name in listing if name and "/" not in name]
    except (OSError, subprocess.CalledProcessError):
        names = [path.name for path in agent_dir.iterdir() if path.is_file()]
    return sorted(names)


def dirty(agent_dir):
    try:
        status = subprocess.run(["git", "status", "--porcelain", "--", "."], cwd=agent_dir, check=True,
                                capture_output=True, text=True).stdout
    except (OSError, subprocess.CalledProcessError):
        return False
    return bool(status.strip())


def build(agent_dir, out_dir, key_path, version=None, allow_dirty=False, trusted_keys=None):
    """Writes the three release files; returns their paths. Raises SystemExit with a reason."""
    from cryptography.hazmat.primitives import serialization
    from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

    agent_dir = Path(agent_dir)
    updater = load_updater(agent_dir)
    source = (agent_dir / "orbit_agent.py").read_text(encoding="utf-8")
    match = updater._AGENT_VERSION_ASSIGN_RE.search(source)
    agent_version = updater.normalize_version_string(match.group(1)) if match else ""
    version = updater.normalize_version_string(version) if version else agent_version
    if not version or version != agent_version:
        raise SystemExit(f"Version {version!r} does not match AGENT_VERSION {agent_version!r} in orbit_agent.py.")
    if dirty(agent_dir) and not allow_dirty:
        raise SystemExit("Orbit-Windows-Agent has uncommitted changes. Commit them first (or pass --allow-dirty for a dry run).")

    key_path = Path(key_path).expanduser()
    if os.name != "nt" and key_path.stat().st_mode & 0o077:
        raise SystemExit(f"{key_path} is readable by others. Run: chmod 600 {key_path}")
    private_key = serialization.load_pem_private_key(key_path.read_bytes(), password=None)
    if not isinstance(private_key, Ed25519PrivateKey):
        raise SystemExit(f"{key_path} is not an Ed25519 private key.")
    public = base64.b64encode(private_key.public_key().public_bytes(
        serialization.Encoding.Raw, serialization.PublicFormat.Raw)).decode()
    trusted = updater.UPDATE_SIGNING_KEYS if trusted_keys is None else trusted_keys
    if public not in trusted:
        raise SystemExit(f"The agent does not trust this key ({public}). Add it to UPDATE_SIGNING_KEYS first.")

    files = {}
    for name in tracked_files(agent_dir):
        path = agent_dir / name
        if (path.is_file() and name not in updater.PRESERVED_FILENAMES
                and Path(name).suffix.lower() in updater.UPDATABLE_EXTENSIONS and updater._FILE_NAME_RE.match(name)):
            files[name] = path.read_bytes()
    if "orbit_agent.py" not in files:
        raise SystemExit("orbit_agent.py is not tracked by git.")

    manifest = json.dumps({"format": updater.MANIFEST_FORMAT, "product": "orbit-pc-companion", "version": version,
                           "files": {name: hashlib.sha256(data).hexdigest() for name, data in sorted(files.items())}},
                          indent=2, sort_keys=True).encode("utf-8") + b"\n"
    signature = base64.b64encode(private_key.sign(manifest)) + b"\n"
    updater.verify_manifest(manifest, signature, keys=(public,))  # the agent's own check

    out_dir = Path(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    archive_path = out_dir / f"Orbit-Windows-Agent-{version}.zip"
    with zipfile.ZipFile(archive_path, "w", compression=zipfile.ZIP_DEFLATED) as archive:
        for name, data in sorted(files.items()):
            archive.writestr(f"Orbit-Windows-Agent/{name}", data)
    manifest_path = out_dir / updater.MANIFEST_ASSET
    signature_path = out_dir / updater.SIGNATURE_ASSET
    manifest_path.write_bytes(manifest)
    signature_path.write_bytes(signature)
    return archive_path, manifest_path, signature_path, version, len(files)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--version", help="release version (default: AGENT_VERSION)")
    parser.add_argument("--key", default=str(DEFAULT_KEY), help=f"Ed25519 private key (default {DEFAULT_KEY})")
    parser.add_argument("--out", help="output folder (default output/release-<version>)")
    parser.add_argument("--agent-dir", default=str(AGENT_DIR))
    parser.add_argument("--allow-dirty", action="store_true", help="sign uncommitted files (dry runs only)")
    args = parser.parse_args(argv)
    out = args.out
    if out is None:
        updater = load_updater(Path(args.agent_dir))
        match = updater._AGENT_VERSION_ASSIGN_RE.search((Path(args.agent_dir) / "orbit_agent.py").read_text(encoding="utf-8"))
        out = REPO / "output" / f"release-{updater.normalize_version_string(args.version or match.group(1))}"
    archive, manifest, signature, version, count = build(args.agent_dir, out, args.key, args.version, args.allow_dirty)
    print(f"Signed Orbit PC Companion {version} ({count} files).")
    for path in (archive, manifest, signature):
        print(f"  {path}")
    print(f"Upload all three to the GitHub release tagged pc-v{version}"
          + (" and tick 'Set as a pre-release'." if any(c.isalpha() for c in version) else "."))


if __name__ == "__main__":
    main()
