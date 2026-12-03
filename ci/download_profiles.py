"""Downloads BePresent's App Store provisioning profiles from App Store Connect.

Reads the API key from ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_PATH, and the
profile names from the command line. Installs each profile where Xcode looks
for it and prints the team ID to stdout.
"""
import base64
import json
import os
import pathlib
import subprocess
import sys
import time
import urllib.parse
import urllib.request

import jwt  # PyJWT, installed by the workflow


def token() -> str:
    key = pathlib.Path(os.environ["ASC_KEY_PATH"]).read_text()
    now = int(time.time())
    return jwt.encode(
        {"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"},
        key,
        algorithm="ES256",
        headers={"kid": os.environ["ASC_KEY_ID"], "typ": "JWT"},
    )


def fetch_profile(name: str, auth: str) -> dict:
    query = urllib.parse.urlencode({
        "filter[name]": name,
        "filter[profileType]": "IOS_APP_STORE",
        "filter[profileState]": "ACTIVE",
        "fields[profiles]": "name,uuid,profileContent,expirationDate",
    })
    req = urllib.request.Request(
        f"https://api.appstoreconnect.apple.com/v1/profiles?{query}",
        headers={"Authorization": f"Bearer {auth}"},
    )
    with urllib.request.urlopen(req) as resp:
        data = json.load(resp)["data"]
    # filter[name] can match on prefix, so insist on the exact name.
    matches = [p for p in data if p["attributes"]["name"] == name]
    if not matches:
        sys.exit(
            f"::error::No active App Store provisioning profile named '{name}' was found. "
            "Check the name at developer.apple.com > Certificates, IDs & Profiles > Profiles, "
            "and make sure it is not expired or invalid."
        )
    return max(matches, key=lambda p: p["attributes"]["expirationDate"])


def main() -> None:
    auth = token()
    dirs = [
        pathlib.Path.home() / "Library/MobileDevice/Provisioning Profiles",
        pathlib.Path.home() / "Library/Developer/Xcode/UserData/Provisioning Profiles",
    ]
    for d in dirs:
        d.mkdir(parents=True, exist_ok=True)

    team_id = None
    for name in sys.argv[1:]:
        attrs = fetch_profile(name, auth)["attributes"]
        content = base64.b64decode(attrs["profileContent"])
        for d in dirs:
            (d / f"{attrs['uuid']}.mobileprovision").write_bytes(content)
        print(f"Installed '{name}' ({attrs['uuid']}), expires {attrs['expirationDate']}", file=sys.stderr)

        decoded = subprocess.run(
            ["security", "cms", "-D", "-i", str(dirs[0] / f"{attrs['uuid']}.mobileprovision")],
            check=True, capture_output=True,
        ).stdout
        plist = subprocess.run(
            ["plutil", "-extract", "TeamIdentifier.0", "raw", "-o", "-", "-"],
            input=decoded, check=True, capture_output=True,
        ).stdout.decode().strip()
        team_id = team_id or plist

    print(team_id)


if __name__ == "__main__":
    main()
