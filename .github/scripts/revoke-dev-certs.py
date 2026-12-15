#!/usr/bin/env python3
"""Revokes the account's Apple Development certificates before a build signs.

Every cloud build has Xcode create a fresh Apple Development certificate, and the old ones
then block the next build ("already has a certificate for this machine", or the account's
certificate limit). Distribution certificates are left alone.

Needs ASC_KEY_ID, ASC_ISSUER_ID and KEY_PATH (the .p8 file) in the environment.
A failure here only warns: the build may still sign.
"""
import base64, json, os, subprocess, time, urllib.error, urllib.request

DEVELOPMENT = {"DEVELOPMENT", "IOS_DEVELOPMENT", "MAC_APP_DEVELOPMENT"}


def b64(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def token():
    header = {"alg": "ES256", "kid": os.environ["ASC_KEY_ID"], "typ": "JWT"}
    now = int(time.time())
    claims = {"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"}
    signing = b64(json.dumps(header).encode()) + "." + b64(json.dumps(claims).encode())
    der = subprocess.run(["openssl", "dgst", "-sha256", "-sign", os.environ["KEY_PATH"]],
                         input=signing.encode(), capture_output=True, check=True).stdout
    # openssl gives the signature as DER (two integers); a JWT wants them as 32 bytes each.
    assert der[0] == 0x30
    i = 2 if der[1] < 0x80 else 2 + (der[1] & 0x7F)
    parts = []
    for _ in range(2):
        assert der[i] == 0x02
        length = der[i + 1]
        parts.append(der[i + 2:i + 2 + length].lstrip(b"\x00").rjust(32, b"\x00"))
        i += 2 + length
    return signing + "." + b64(parts[0] + parts[1])


def call(method, path):
    request = urllib.request.Request("https://api.appstoreconnect.apple.com" + path, method=method,
                                     headers={"Authorization": "Bearer " + token()})
    try:
        with urllib.request.urlopen(request, timeout=60) as response:
            body = response.read()
            return response.status, json.loads(body) if body else {}
    except urllib.error.HTTPError as error:
        try:
            return error.code, json.loads(error.read() or b"{}")
        except ValueError:
            return error.code, {}


def main():
    status, listing = call("GET", "/v1/certificates?limit=200&fields[certificates]=certificateType")
    if status != 200:
        print("::warning::Couldn't list signing certificates (HTTP %d); leaving them as they are." % status)
        return
    old = [c["id"] for c in listing.get("data", []) if c["attributes"].get("certificateType") in DEVELOPMENT]
    revoked = 0
    for identifier in old:
        status, _ = call("DELETE", "/v1/certificates/" + identifier)
        if status in (200, 204, 404):
            revoked += 1
        else:
            print("::warning::Couldn't revoke one development certificate (HTTP %d)." % status)
    print("%d development certificate(s) found, %d revoked." % (len(old), revoked))


try:
    main()
except Exception as error:  # never the reason a build fails
    print("::warning::Certificate clean-up skipped: %s" % type(error).__name__)
