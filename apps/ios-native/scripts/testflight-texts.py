#!/usr/bin/env python3
"""What TestFlight says about Kore's builds, read and written with Apple's API.

  testflight-texts.py status                       the newest builds and their groups
  testflight-texts.py what-to-test BUILD FILE      a build's What to Test, from FILE
  testflight-texts.py describe OLD NEW             OLD becomes NEW in the public description

The two that write say what they would do; `--write` does it. Uploads stay with
testflight.sh. The key lives outside the repo, in ~/.appstoreconnect/kore-testflight
(AuthKey_<key id>.p8 and issuer_id), and nothing here prints it.
"""
import base64
import json
import pathlib
import re
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

BUNDLE = "app.kore.native.proto"
HOME = pathlib.Path.home() / ".appstoreconnect" / "kore-testflight"
API = "https://api.appstoreconnect.apple.com"


def b64(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def raw_signature(der):
    """openssl's DER signature as the 64 bytes a token wants."""
    def number(at):
        if der[at] != 2:
            sys.exit("the signature isn't what openssl should write")
        end = at + 2 + der[at + 1]
        return der[at + 2:end].lstrip(b"\0").rjust(32, b"\0"), end
    first, at = number(2)
    second, _ = number(at)
    return first + second


def token(home=HOME):
    keys = sorted(home.glob("AuthKey_*.p8"))
    if len(keys) != 1:
        sys.exit(f"one AuthKey_*.p8 is needed in {home}, found {len(keys)}")
    issuer = (home / "issuer_id").read_text().strip()
    if not re.fullmatch(r"[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}", issuer):
        sys.exit("issuer_id doesn't hold an issuer id")
    for file in [keys[0], home / "issuer_id"]:
        if file.stat().st_mode & 0o077:
            sys.exit(f"{file.parent} can be read by others: chmod -R go-rwx it")
    now = int(time.time())
    head = {"alg": "ES256", "kid": keys[0].stem.removeprefix("AuthKey_"), "typ": "JWT"}
    body = {"iss": issuer, "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"}
    signed = ".".join(b64(json.dumps(part).encode()) for part in (head, body))
    der = subprocess.run(["openssl", "dgst", "-sha256", "-sign", str(keys[0])], input=signed.encode(), capture_output=True)
    if der.returncode:
        sys.exit("openssl can't sign with the key")
    return f"{signed}.{b64(raw_signature(der.stdout))}"


def call(path, method="GET", data=None, **query):
    url = API + path + ("?" + urllib.parse.urlencode(query) if query else "")
    request = urllib.request.Request(url, method=method, data=json.dumps({"data": data}).encode() if data else None)
    request.add_header("Authorization", "Bearer " + call.token)
    request.add_header("Content-Type", "application/json")
    try:
        with urllib.request.urlopen(request, timeout=30) as answer:
            return json.load(answer)
    except urllib.error.HTTPError as error:
        try:
            said = "; ".join(f"{one.get('title')}: {one.get('detail')}" for one in json.load(error)["errors"])
        except (ValueError, KeyError):
            said = "no reason given"
        sys.exit(f"{method} {path}: {error.code}, {said}")


def app():
    found = [one["id"] for one in call("/v1/apps", **{"filter[bundleId]": BUNDLE})["data"] if one["attributes"]["bundleId"] == BUNDLE]
    return found[0] if found else sys.exit(f"this key sees no app {BUNDLE}")


def status():
    kore = app()
    for build in call("/v1/builds", **{"filter[app]": kore, "sort": "-uploadedDate", "limit": 5})["data"]:
        about = build["attributes"]
        beta = call(f"/v1/builds/{build['id']}/buildBetaDetail")["data"]["attributes"]
        texts = call(f"/v1/builds/{build['id']}/betaBuildLocalizations")["data"]
        written = [one["attributes"]["locale"] for one in texts if one["attributes"].get("whatsNew")]
        print(about["version"], about["processingState"], "expired" if about["expired"] else "current",
              "internal", beta["internalBuildState"], "external", beta["externalBuildState"],
              "What to Test:", ", ".join(written) or "empty")
    for group in call(f"/v1/apps/{kore}/betaGroups")["data"]:
        print("group", group["attributes"]["name"], "internal" if group["attributes"]["isInternalGroup"] else "external")


def what_to_test(number, file, write):
    text = pathlib.Path(file).read_text().strip()
    if not 0 < len(text) <= 4000:
        sys.exit(f"What to Test takes 1 to 4000 characters, {file} has {len(text)}")
    builds = call("/v1/builds", **{"filter[app]": app(), "filter[version]": number})["data"]
    if len(builds) != 1:
        sys.exit(f"{len(builds)} builds are numbered {number}")
    texts = call(f"/v1/builds/{builds[0]['id']}/betaBuildLocalizations")["data"]
    for one in texts:
        print(f"{number} {one['attributes']['locale']}: {len(one['attributes'].get('whatsNew') or '')} characters become {len(text)}")
        if write:
            call(f"/v1/betaBuildLocalizations/{one['id']}", "PATCH",
                 {"type": "betaBuildLocalizations", "id": one["id"], "attributes": {"whatsNew": text}})
    if not texts:
        print(f"{number} en-US: {len(text)} characters, new")
        if write:
            call("/v1/betaBuildLocalizations", "POST", {
                "type": "betaBuildLocalizations", "attributes": {"locale": "en-US", "whatsNew": text},
                "relationships": {"build": {"data": {"type": "builds", "id": builds[0]["id"]}}}})


def describe(old, new, write):
    for one in call(f"/v1/apps/{app()}/betaAppLocalizations")["data"]:
        locale, text = one["attributes"]["locale"], one["attributes"].get("description") or ""
        if text.count(old) != 1:
            sys.exit(f"{locale}: the sentence is there {text.count(old)} times, nothing more is written. The text:\n{text}")
        print(f"{locale}:\n{text.replace(old, new)}")
        if write:
            call(f"/v1/betaAppLocalizations/{one['id']}", "PATCH",
                 {"type": "betaAppLocalizations", "id": one["id"], "attributes": {"description": text.replace(old, new)}})


def main(words):
    write = "--write" in words
    asked = [word for word in words if word != "--write"]
    jobs = {"status": (0, lambda: status()), "what-to-test": (2, lambda *a: what_to_test(*a, write)), "describe": (2, lambda *a: describe(*a, write))}
    if not asked or asked[0] not in jobs or len(asked) - 1 != jobs[asked[0]][0]:
        sys.exit(__doc__)
    call.token = token()
    jobs[asked[0]][1](*asked[1:])
    if asked[0] != "status":
        print("written" if write else "nothing written: add --write")


if __name__ == "__main__":
    main(sys.argv[1:])
