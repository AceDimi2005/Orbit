"""Phone-local notification rules (quiet hours, snooze, muted PCs) and the event-feed helpers the iPhone, its
Notification Service Extension and the Mac share: categories, thread ids, digest links, relevance. Compiles the
production Swift files with a small test runner (swiftc, Foundation only). Nothing touches a device."""
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]


def main():
    sources = [ROOT / "Orbit-iOS/Shared/OrbitEventFeed.swift", ROOT / "Orbit-iOS/Shared/OrbitNotificationRules.swift",
               ROOT / "Orbit-iOS/Tests/OrbitNotificationRulesTests.swift"]
    with tempfile.TemporaryDirectory() as folder:
        binary = Path(folder) / "rules"
        subprocess.run(["swiftc", "-swift-version", "6", "-parse-as-library", "-o", str(binary), *map(str, sources)], check=True)
        result = subprocess.run([str(binary)], capture_output=True, text=True)
    print(result.stdout.strip())
    if result.returncode != 0:
        sys.exit(1)


if __name__ == "__main__":
    main()
