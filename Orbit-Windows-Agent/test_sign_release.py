"""tools/sign_release.py: what it signs is exactly what the agent's updater installs."""
import base64
import importlib.util
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

import orbit_updater as updater

TOOL = Path(__file__).resolve().parent.parent / "tools" / "sign_release.py"


def load_tool():
    spec = importlib.util.spec_from_file_location("sign_release", TOOL)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


@unittest.skipUnless(TOOL.is_file(), "tools/ is not shipped to PCs")
class SignReleaseTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.agent = self.root / "agent"
        self.agent.mkdir()
        (self.agent / "orbit_agent.py").write_text('AGENT_VERSION = "9.1.0b2"\n', encoding="utf-8")
        (self.agent / "orbit_tray.py").write_text("# tray\n", encoding="utf-8")
        (self.agent / ".orbit-token").write_text("secret", encoding="utf-8")
        (self.agent / "notes.exe").write_bytes(b"MZ")
        # The tool imports orbit_updater from the agent folder it signs.
        (self.agent / "orbit_updater.py").write_text(Path(updater.__file__).read_text(encoding="utf-8"), encoding="utf-8")
        self.key = Ed25519PrivateKey.generate()
        self.key_path = self.root / "key.pem"
        self.key_path.write_bytes(self.key.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
                                                         serialization.NoEncryption()))
        os.chmod(self.key_path, 0o600)
        self.public = base64.b64encode(self.key.public_key().public_bytes(
            serialization.Encoding.Raw, serialization.PublicFormat.Raw)).decode()
        self.tool = load_tool()

    def build(self, **options):
        return self.tool.build(self.agent, self.root / "out", self.key_path, allow_dirty=True,
                               trusted_keys=(self.public,), **options)

    def test_signed_release_installs_through_the_updater(self):
        archive, manifest, signature, version, count = self.build()
        self.assertEqual((version, archive.name), ("9.1.0b2", "Orbit-Windows-Agent-9.1.0b2.zip"))
        verified = updater.verify_manifest(manifest.read_bytes(), signature.read_bytes(), keys=(self.public,))
        self.assertEqual(set(verified["files"]), {"orbit_agent.py", "orbit_tray.py", "orbit_updater.py"})
        with tempfile.TemporaryDirectory() as target:
            written = updater.apply_update_archive(archive.read_bytes(), verified, target_dir=target)
            self.assertIn("orbit_agent.py", written)
            self.assertFalse((Path(target) / ".orbit-token").exists())

    def test_refuses_a_version_other_than_agent_version_and_untrusted_keys(self):
        with self.assertRaises(SystemExit):
            self.build(version="9.1.0")
        with self.assertRaises(SystemExit):
            self.tool.build(self.agent, self.root / "out", self.key_path, allow_dirty=True, trusted_keys=("other",))

    @unittest.skipIf(os.name == "nt", "POSIX permissions")
    def test_refuses_a_key_others_can_read(self):
        os.chmod(self.key_path, 0o644)
        with self.assertRaises(SystemExit):
            self.build()


if __name__ == "__main__":
    unittest.main()
