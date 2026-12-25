#!/usr/bin/env python3
"""Prepare this Mac for App Store signing using an App Store Connect API key (no Xcode GUI needed).

- Registers this Mac's provisioning UDID as a device (needed for macOS development profiles).
- Ensures Apple Development, Apple Distribution and Mac Installer Distribution certificates exist in the
  login keychain; missing ones are created via the API from a locally generated key + CSR and imported.

Uses only python3 stdlib + the `openssl` and `security` CLIs. Env: ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_PATH.
"""
import base64, json, os, re, subprocess, sys, tempfile, time, urllib.request, urllib.error, urllib.parse

KEY_ID = os.environ["ASC_KEY_ID"]; ISSUER = os.environ["ASC_ISSUER_ID"]; KEY_PATH = os.path.expanduser(os.environ["ASC_KEY_PATH"])
API = "https://api.appstoreconnect.apple.com/v1"
WORK = os.path.expanduser("~/.appstoreconnect/signing"); os.makedirs(WORK, exist_ok=True); os.chmod(WORK, 0o700)

def b64u(b): return base64.urlsafe_b64encode(b).rstrip(b"=").decode()

def der_to_raw(sig):
    # DER ECDSA-Sig-Value -> 64-byte r||s
    assert sig[0] == 0x30; i = 2
    assert sig[i] == 0x02; l = sig[i+1]; r = sig[i+2:i+2+l]; i += 2 + l
    assert sig[i] == 0x02; l = sig[i+1]; s = sig[i+2:i+2+l]
    return r[-32:].rjust(32, b"\0") + s[-32:].rjust(32, b"\0")

def jwt():
    now = int(time.time())
    header = b64u(json.dumps({"alg": "ES256", "kid": KEY_ID, "typ": "JWT"}).encode())
    payload = b64u(json.dumps({"iss": ISSUER, "iat": now, "exp": now + 1200, "aud": "appstoreconnect-v1"}).encode())
    signing = f"{header}.{payload}".encode()
    with tempfile.NamedTemporaryFile(delete=False) as f: f.write(signing); p = f.name
    der = subprocess.run(["openssl", "dgst", "-sha256", "-sign", KEY_PATH, p], capture_output=True, check=True).stdout
    os.unlink(p)
    return f"{header}.{payload}.{b64u(der_to_raw(der))}"

TOKEN = jwt()
def api(method, path, body=None):
    req = urllib.request.Request(API + path, method=method, data=json.dumps(body).encode() if body else None,
                                 headers={"Authorization": f"Bearer {TOKEN}", "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=60) as r: return json.loads(r.read() or b"{}")
    except urllib.error.HTTPError as e:
        msg = e.read().decode(errors="replace")
        raise SystemExit(f"ASC API {method} {path} -> {e.code}: {msg[:600]}")

def sh(*cmd, check=True, **kw): return subprocess.run(cmd, capture_output=True, text=True, check=check, **kw)

# ---------- 0. Dedicated build keychain (no GUI prompts: we know its password) ----------
LOGIN_KC = os.path.expanduser("~/Library/Keychains/login.keychain-db")
BUILD_KC = os.path.expanduser("~/Library/Keychains/schrodinger-build.keychain-db")
ENV_FILE = os.path.expanduser("~/.schrodinger-asc.env")
def keychain_passwords():
    """Every password stored for the build keychain, newest first. Older versions of this script did not see the stored
    one (build.command sources the file without exporting it) and added a new line on every run, so the password the
    keychain was made with can be on any line."""
    found = [os.environ.get("SCHRODINGER_KC_PASS") or ""]
    if os.path.exists(ENV_FILE):
        lines = re.findall(r"^(?:export\s+)?SCHRODINGER_KC_PASS=(.*)$", open(ENV_FILE).read(), re.M)
        found += [l.strip().strip("\"'") for l in reversed(lines)]
    return [p for p in dict.fromkeys(found) if p]
def store_password(pw):
    """The last line wins when build.command sources the file; nothing is removed."""
    text = open(ENV_FILE).read() if os.path.exists(ENV_FILE) else ""
    with open(ENV_FILE, "a") as f: f.write(("" if not text or text.endswith("\n") else "\n") + f"SCHRODINGER_KC_PASS={pw}\n")
    os.chmod(ENV_FILE, 0o600)
KC_PASS = ""
def ensure_build_keychain():
    global KC_PASS
    stored = keychain_passwords()
    if not os.path.exists(BUILD_KC):
        import secrets
        KC_PASS = secrets.token_urlsafe(24)
        store_password(KC_PASS)
        sh("security", "create-keychain", "-p", KC_PASS, BUILD_KC)
        print("keychain: created schrodinger-build")
        sh("security", "unlock-keychain", "-p", KC_PASS, BUILD_KC, check=False)
    else:
        # Locked first: unlocking a keychain that is already unlocked accepts any password.
        sh("security", "lock-keychain", BUILD_KC, check=False)
        KC_PASS = next((p for p in stored if sh("security", "unlock-keychain", "-p", p, BUILD_KC, check=False).returncode == 0), "")
        if KC_PASS:
            if stored[0] != KC_PASS: store_password(KC_PASS)
            print(f"keychain: unlocked (stored password {stored.index(KC_PASS) + 1} of {len(stored)})")
        else:
            # Stop here (3 = locked: build.command skips archive and upload). Going on would only put up password prompts.
            print(f"keychain: LOCKED, none of the {len(stored)} stored passwords opens schrodinger-build; not signing")
            sys.exit(3)
    sh("security", "set-keychain-settings", BUILD_KC, check=False)          # never auto-lock
    current = [l.strip().strip('"') for l in sh("security", "list-keychains", "-d", "user").stdout.splitlines()]
    current = [k for k in current if os.path.isfile(k)]                     # an empty entry would become a folder
    if BUILD_KC not in current:
        sh("security", "list-keychains", "-d", "user", "-s", BUILD_KC, *current)
        print("keychain: added to search list")

# ---------- 1. Device registration (this Mac) ----------
def provisioning_udid():
    out = sh("system_profiler", "SPHardwareDataType").stdout
    m = re.search(r"Provisioning UDID:\s*([0-9A-Fa-f-]+)", out) or re.search(r"Hardware UUID:\s*([0-9A-Fa-f-]+)", out)
    return m.group(1) if m else None

def ensure_device():
    udid = provisioning_udid()
    if not udid: print("device: could not read UDID; skipping"); return
    devs = api("GET", "/devices?filter[platform]=MAC_OS&limit=200")["data"]
    if any(d["attributes"]["udid"].lower() == udid.lower() for d in devs): print(f"device: already registered ({udid})"); return
    name = sh("scutil", "--get", "ComputerName", check=False).stdout.strip() or "Mac"
    api("POST", "/devices", {"data": {"type": "devices", "attributes": {"name": name[:50], "platform": "MAC_OS", "udid": udid}}})
    print(f"device: registered {name} ({udid})")

# ---------- 2. Certificates ----------
WANT = {  # keychain identity name prefix -> ASC certificateType
    "Apple Development": "DEVELOPMENT",
    "Apple Distribution": "DISTRIBUTION",
    "3rd Party Mac Developer Installer": "MAC_INSTALLER_DISTRIBUTION",
}
def local_identities(kc=None):
    return sh("security", "find-identity", "-v", *( [kc] if kc else [] ), check=False).stdout

def saved_pair_usable(key, cer):
    """Whether both files are there, the certificate has not expired, and the key is the certificate's own."""
    if not (os.path.exists(key) and os.path.exists(cer)): return False
    if sh("openssl", "x509", "-inform", "DER", "-in", cer, "-noout", "-checkend", "86400", check=False).returncode != 0: return False
    a = sh("openssl", "x509", "-inform", "DER", "-in", cer, "-noout", "-pubkey", check=False).stdout.strip()
    b = sh("openssl", "pkey", "-in", key, "-pubout", check=False).stdout.strip()
    return bool(a) and a == b

def import_pair(key, cer):
    """Puts a key and its certificate in the build keychain. Returns a warning to print, or nothing."""
    sh("security", "import", key, "-k", BUILD_KC, "-A", "-T", "/usr/bin/codesign", "-T", "/usr/bin/security", "-T", "/usr/bin/productbuild", check=False)
    sh("security", "import", cer, "-k", BUILD_KC, "-A", "-T", "/usr/bin/codesign", "-T", "/usr/bin/productbuild", check=False)
    # Pre-authorize Apple's signing tools so no UI prompt ever appears.
    r = sh("security", "set-key-partition-list", "-S", "apple-tool:,apple:,codesign:,productbuild:", "-s", "-k", KC_PASS, BUILD_KC, check=False)
    return "" if r.returncode == 0 else " [partition-list warning: " + r.stderr.strip()[:120] + "]"

def ensure_cert(name, ctype):
    # Identities Xcode already installed in the login keychain are usable (Xcode authorized them). Anything we
    # create goes into the build keychain, where codesign is pre-authorized without a prompt.
    in_login = name in local_identities(LOGIN_KC)
    in_build = name in local_identities(BUILD_KC)
    if in_build: print(f"cert: {name} present (build keychain)"); return
    if in_login and ctype != "MAC_INSTALLER_DISTRIBUTION": print(f"cert: {name} present (login keychain)"); return
    if in_login and ctype == "MAC_INSTALLER_DISTRIBUTION":
        # Our earlier import landed in the login keychain and prompts on use; remove it to avoid ambiguity.
        for line in local_identities(LOGIN_KC).splitlines():
            if name in line:
                sha = line.split()[1]
                sh("security", "delete-identity", "-Z", sha, LOGIN_KC, check=False)
        print(f"cert: removed login-keychain copy of {name}")
    key = os.path.join(WORK, f"{ctype}.key.pem"); csr = os.path.join(WORK, f"{ctype}.csr"); cer = os.path.join(WORK, f"{ctype}.cer")
    # The key and certificate saved here when the certificate was made: used again when the keychain is new, so that
    # no new certificate is asked of Apple (they are limited in number) and the saved key is not overwritten.
    if saved_pair_usable(key, cer):
        problem = import_pair(key, cer)
        ok = name in local_identities(BUILD_KC)
        print(f"cert: {name} {'restored from the saved key' if ok else 'could NOT be restored from the saved key'}{problem}")
        return
    sh("openssl", "req", "-new", "-newkey", "rsa:2048", "-nodes", "-keyout", key, "-out", csr, "-subj", "/CN=Schrodinger build/O=Ikaika Hussey/C=US")
    os.chmod(key, 0o600)
    csr_pem = open(csr).read()
    # Keep PEM armor as the API expects a PEM CSR string
    try:
        data = api("POST", "/certificates", {"data": {"type": "certificates", "attributes": {"certificateType": ctype, "csrContent": csr_pem}}})
    except SystemExit as e:
        # Common: certificate limit reached → reuse is impossible without the private key; report clearly.
        print(f"cert: {name} could not be created: {e}"); return
    open(cer, "wb").write(base64.b64decode(data["data"]["attributes"]["certificateContent"]))
    problem = import_pair(key, cer)
    print(f"cert: {name} created and imported into build keychain ({data['data']['id']}){problem}")

def ensure_wwdr():
    # Apple Worldwide Developer Relations intermediates (G3 for older certs, G6 for 2025+ certs) in the build keychain.
    for n in ("AppleWWDRCAG3", "AppleWWDRCAG6"):
        try:
            p = os.path.join(WORK, f"{n}.cer")
            if not os.path.exists(p): urllib.request.urlretrieve(f"https://www.apple.com/certificateauthority/{n}.cer", p)
            sh("security", "add-certificates", "-k", BUILD_KC, p, check=False)
        except Exception as e: print(f"wwdr: {n}: {e}")

# ---------- 3. App Store provisioning profiles (manual signing for export) ----------
BUNDLE_ID = os.environ.get("BUNDLE_ID", "org.schrodinger.app")
PROFILE_DIR = os.path.expanduser("~/Library/Developer/Xcode/UserData/Provisioning Profiles")

def local_cert_sha1(name):
    pem = sh("security", "find-certificate", "-c", name, "-p", check=False).stdout
    if "BEGIN CERTIFICATE" not in pem: return None
    import hashlib
    der = base64.b64decode("".join(l for l in pem.splitlines() if "CERTIFICATE" not in l))
    return hashlib.sha1(der).hexdigest().upper()

def api_cert_id(ctype, local_sha1):
    import hashlib
    for c in api("GET", f"/certificates?filter[certificateType]={ctype}&limit=200")["data"]:
        der = base64.b64decode(c["attributes"]["certificateContent"])
        if hashlib.sha1(der).hexdigest().upper() == local_sha1: return c["id"]
    return None

def bundle_id_record(identifier, create_as=None):
    """The App Store Connect record of a bundle id. With create_as (a platform, "IOS"), registers it when missing."""
    found = api("GET", f"/bundleIds?filter[identifier]={identifier}&limit=5")["data"]
    rec = next((b for b in found if b["attributes"]["identifier"] == identifier), None)
    if rec or not create_as: return rec
    rec = api("POST", "/bundleIds", {"data": {"type": "bundleIds", "attributes": {
        "identifier": identifier, "name": "Schrodinger Widget" if identifier.endswith(".widget") else identifier.replace(".", " "),
        "platform": create_as}}})["data"]
    print(f"bundle id: registered {identifier}")
    return rec

def ensure_profile(bid, cert, ptype, name, ext):
    existing = [p for p in api("GET", f"/profiles?filter[name]={urllib.parse.quote(name)}&limit=10")["data"] if p["attributes"]["name"] == name]
    prof = None
    for p in existing:
        certs = api("GET", f"/profiles/{p['id']}/certificates")["data"]
        if p["attributes"]["profileState"] == "ACTIVE" and any(c["id"] == cert for c in certs): prof = p; break
        api("DELETE", f"/profiles/{p['id']}")
    if not prof:
        prof = api("POST", "/profiles", {"data": {"type": "profiles", "attributes": {"name": name, "profileType": ptype},
            "relationships": {"bundleId": {"data": {"type": "bundleIds", "id": bid["id"]}}, "certificates": {"data": [{"type": "certificates", "id": cert}]}}}})["data"]
        print(f"profiles: created {name}")
    else: print(f"profiles: reusing {name}")
    content = base64.b64decode(prof["attributes"]["profileContent"])
    path = os.path.join(PROFILE_DIR, f"{prof['attributes']['uuid']}.{ext}")
    open(path, "wb").write(content)
    return name

WIDGET_ID = BUNDLE_ID + ".widget"   # the iOS widget extension (apple/SchrodingerWidget)

def profile_suffix():
    """Nothing on the Mac mini, else this Mac's name. Each Mac signs with its own certificate, and ensure_profile deletes a
    profile of the same name made for another certificate: with one name, two Macs would delete each other's profiles."""
    host = sh("scutil", "--get", "LocalHostName", check=False).stdout.strip()
    if host.lower() == "ikaikas-mac-mini": return ""
    return " " + (re.sub(r"[^A-Za-z0-9]+", " ", host).strip() or "other Mac")

def ensure_profiles():
    bid = bundle_id_record(BUNDLE_ID)
    if not bid: print(f"profiles: bundle id {BUNDLE_ID} not found"); return {}
    sha = local_cert_sha1("Apple Distribution")
    cert = api_cert_id("DISTRIBUTION", sha) if sha else None
    if not cert: print("profiles: local Apple Distribution certificate not found in the team; cannot build profiles"); return {}
    os.makedirs(PROFILE_DIR, exist_ok=True)
    out = {}
    suffix = profile_suffix()
    for ptype, name, ext in (("IOS_APP_STORE", "Schrodinger iOS App Store", "mobileprovision"), ("MAC_APP_STORE", "Schrodinger macOS App Store", "provisionprofile")):
        out[ptype] = ensure_profile(bid, cert, ptype, name + suffix, ext)
    # The widget extension is signed with a profile of its own. Its Keychain group needs no capability: every
    # profile allows the team's groups.
    try:
        wid = bundle_id_record(WIDGET_ID, create_as="IOS")
        out["WIDGET"] = ensure_profile(wid, cert, "IOS_APP_STORE", "Schrodinger Widget iOS App Store" + suffix, "mobileprovision")
    except SystemExit as e:
        print(f"profiles: widget profile failed: {e}")
    return out

if __name__ == "__main__":
    ensure_build_keychain()
    ensure_device()
    ensure_wwdr()
    for n, t in WANT.items(): ensure_cert(n, t)
    print("identities:\n" + "\n".join(l for l in local_identities().splitlines() if "Apple" in l or "Mac Developer" in l))
    profiles = ensure_profiles()
    os.makedirs("build", exist_ok=True)
    with open("build/profiles.env", "w") as f:
        f.write(f"IOS_PROFILE={json.dumps(profiles.get('IOS_APP_STORE', ''))}\nMAC_PROFILE={json.dumps(profiles.get('MAC_APP_STORE', ''))}\n"
                f"WIDGET_PROFILE={json.dumps(profiles.get('WIDGET', ''))}\n")
