#!/usr/bin/env python3
"""Generate a local runner and configure the CV probe's host permissions."""
import argparse
import os
import plistlib
import subprocess
from pathlib import Path
from xml.etree import ElementTree

ROOT = Path(__file__).resolve().parents[1]
EXAMPLE = ROOT / "flutter_ble" / "example"


def update_plist(path, key, value):
    with path.open("rb") as file:
        contents = plistlib.load(file)
    contents[key] = value
    with path.open("wb") as file:
        plistlib.dump(contents, file)


def configure_android():
    namespace = "http://schemas.android.com/apk/res/android"
    name = f"{{{namespace}}}name"
    ElementTree.register_namespace("android", namespace)
    path = EXAMPLE / "android/app/src/main/AndroidManifest.xml"
    tree = ElementTree.parse(path)
    manifest = tree.getroot()
    declared = {item.get(name) for item in manifest.findall("uses-permission")}
    permissions = {
        "BLUETOOTH": {"maxSdkVersion": "30"},
        "BLUETOOTH_ADMIN": {"maxSdkVersion": "30"},
        "ACCESS_FINE_LOCATION": {"maxSdkVersion": "30"},
        "BLUETOOTH_SCAN": {"usesPermissionFlags": "neverForLocation"},
        "BLUETOOTH_CONNECT": {},
    }
    for permission, attributes in permissions.items():
        full_name = f"android.permission.{permission}"
        if full_name not in declared:
            manifest.insert(0, ElementTree.Element("uses-permission", {
                name: full_name,
                **{f"{{{namespace}}}{key}": value for key, value in attributes.items()},
            }))
    ElementTree.indent(tree)
    tree.write(path, encoding="utf-8", xml_declaration=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("platform", choices=("macos", "ios", "android", "windows"))
    platform = parser.parse_args().platform
    subprocess.run([
        "flutter", "create", f"--platforms={platform}",
        "--project-name=link_ble_example", "--empty", "--no-pub", ".",
    ], cwd=EXAMPLE, check=True, shell=os.name == "nt")

    if platform in ("macos", "ios"):
        update_plist(EXAMPLE / platform / "Runner/Info.plist",
                     "NSBluetoothAlwaysUsageDescription",
                     "Discover and connect to Link modules.")
    if platform == "macos":
        for configuration in ("DebugProfile", "Release"):
            update_plist(EXAMPLE / f"macos/Runner/{configuration}.entitlements",
                         "com.apple.security.device.bluetooth", True)
    if platform == "android":
        configure_android()


if __name__ == "__main__":
    main()
