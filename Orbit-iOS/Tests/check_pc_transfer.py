"""Compile and run the iPhone → Apple TV/Mac PC transfer (Shared/OrbitLocalPCTransfer.swift).

Checks the X25519 + commitment + 6-digit code + HKDF/AES-GCM exchange, then runs a sender and a receiver
over a loopback TCP connection without Bonjour, so nothing is announced on the network.
"""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
with tempfile.TemporaryDirectory(prefix="orbit-pc-transfer-") as directory:
    binary = Path(directory) / "pc-transfer-tests"
    subprocess.run([
        "swiftc", "-swift-version", "6", "-strict-concurrency=complete", "-parse-as-library",
        str(ROOT / "Orbit-iOS/Shared/OrbitPCSync.swift"),
        str(ROOT / "Orbit-iOS/Shared/OrbitLocalPCTransfer.swift"),
        str(ROOT / "Orbit-iOS/Tests/OrbitPCTransferTests.swift"),
        "-o", str(binary),
    ], check=True)
    result = subprocess.run([str(binary)], check=True, timeout=60, capture_output=True, text=True)
    print(result.stdout, end="")
    assert "ok: loopback transfer" in result.stdout, "the loopback transfer did not run"
