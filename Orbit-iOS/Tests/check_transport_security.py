#!/usr/bin/env python3
"""Every Orbit app and extension may talk to a PC at its Tailscale address.

App Transport Security refuses the PC's own certificate before Orbit's pin decides, except on local addresses
(NSAllowsLocalNetworking) and the domains listed in Info.plist. Tailscale's addresses are not local ones for it, so
without these entries a PC's secondary address never connects, although `curl` and the PC's logs look fine.
Address ranges as keys need iOS 17, macOS 14, tvOS 17 or watchOS 10: Orbit's minimum versions.
"""
import ipaddress
from pathlib import Path
import plistlib
import re

ROOT = Path(__file__).resolve().parents[1]
# Tailscale's own ranges (https://tailscale.com/kb/1015/100.x-addresses) and its MagicDNS names.
RANGES = ("100.64.0.0/10", "fd7a:115c:a1e0::/48")
MINIMUM = {"IPHONEOS": 17, "MACOSX": 14, "TVOS": 17, "WATCHOS": 10}

plists = [path for path in sorted(ROOT.glob("Orbit*/Info.plist"))]
networking = []
for path in plists:
    rules = plistlib.loads(path.read_bytes()).get("NSAppTransportSecurity")
    if rules is None:
        continue
    networking.append(path.parent.name)
    assert rules.get("NSAllowsLocalNetworking") is True, path
    assert not rules.get("NSAllowsArbitraryLoads"), f"{path}: the whole internet needs no exception"
    domains = rules["NSExceptionDomains"]
    assert set(domains) == {*RANGES, "ts.net"}, f"{path}: {sorted(domains)}"
    assert all(rule.get("NSExceptionAllowsInsecureHTTPLoads") is True for rule in domains.values()), path
    assert domains["ts.net"].get("NSIncludesSubdomains") is True, path

assert {"Orbit", "OrbitMac", "OrbitTV", "OrbitShare", "OrbitWidgets", "OrbitWatch", "OrbitWatchWidgets"} <= set(networking), networking
assert all(ipaddress.ip_network(entry) for entry in RANGES)

project = (ROOT / "Orbit.xcodeproj/project.pbxproj").read_text()
for platform, minimum in MINIMUM.items():
    versions = [float(value) for value in re.findall(rf"{platform}_DEPLOYMENT_TARGET = ([\d.]+);", project)]
    assert versions and min(versions) >= minimum, (platform, versions)

print(f"Transport security: {len(networking)} apps and extensions can use a PC's Tailscale address")
