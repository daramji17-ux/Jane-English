"""Publish verified simulator screenshots for Jane English iOS 1.0 build 1 only.
Uses the existing repository App Store Connect API secrets, never prints tokens.
Does not change build, metadata, pricing, availability, or release settings.
"""
import hashlib
import io
import os
import time
from pathlib import Path
import jwt
import requests
from PIL import Image, ImageChops, ImageStat

APP = "6849295419"
API = "https://api.appstoreconnect.apple.com"
VERSION = "1.0"
BUILD = "1"
LAYOUTS = {"iphone": {(1206, 2622), (1179, 2556)}, "ipad": {(2064, 2752)}}
STATES_DONE = {"WAITING_FOR_REVIEW", "IN_REVIEW", "ACCEPTED", "PENDING_APPLE_RELEASE", "PROCESSING_FOR_DISTRIBUTION", "READY_FOR_DISTRIBUTION"}
key = os.environ["ASC_PRIVATE_KEY"]
kid = os.environ["ASC_KEY_ID"]
issuer = os.environ["ASC_ISSUER_ID"]

def api(method, path, body=None, params=None):
    token = jwt.encode({"iss": issuer, "iat": int(time.time()), "exp": int(time.time()) + 1190, "aud": "appstoreconnect-v1"}, key, algorithm="ES256", headers={"kid": kid, "typ": "JWT"})
    r = requests.request(method, API + "/v1/" + path, params=params, json=body, headers={"Authorization": "Bearer " + token}, timeout=60, allow_redirects=False)
    if not r.ok:
        try:
            errs = r.json()["errors"]
            message = "; ".join(str(e.get("code", "")) + ": " + str(e.get("title", "")) for e in errs)
        except Exception:
            message = "No JSON error details"
        raise RuntimeError(f"{method} {path}: HTTP {r.status_code} {message}")
    return r.json() if r.content else {}

def get(path, params=None):
    return api("GET", path, params=params)["data"]

def rel(t, i):
    return {"data": {"type": t, "id": i}}

def new(t, attributes=None, relationships=None):
    data = {"type": t}
    if attributes is not None: data["attributes"] = attributes
    if relationships is not None: data["relationships"] = relationships
    return api("POST", t, {"data": data})["data"]

def patch(t, i, attributes):
    return api("PATCH", f"{t}/{i}", {"data":{"type":t,"id":i,"attributes":attributes}})["data"]

def only(rows, label):
    if len(rows) != 1: raise RuntimeError(f"Expected one {label}; found {len(rows)}")
    return rows[0]

def state(v):
    return v["attributes"].get("appVersionState", v["attributes"].get("appStoreState"))

app = get(f"apps/{APP}")
assert app["attributes"]["bundleId"] == "com.martinstudio.janeenglish"
version = only(get(f"apps/{APP}/appStoreVersions", {"filter[versionString]": VERSION, "filter[platform]": "IOS"}), "iOS version")
vid = version["id"]
assert version["attributes"]["versionString"] == VERSION
assert version["attributes"]["releaseType"] == "AFTER_APPROVAL", "Automatic release not enabled; refusing to proceed."
build = get(f"appStoreVersions/{vid}/build")
assert build["attributes"]["version"] == BUILD and build["attributes"]["processingState"] == "VALID", "Expected verified TestFlight build 1"
print(f"Jane English iOS {VERSION} build {BUILD}, state={state(version)}", flush=True)
if state(version) in STATES_DONE:
    print("Version is already submitted or distributed; no changes.")
    raise SystemExit(0)
assert state(version) in {"PREPARE_FOR_SUBMISSION", "READY_FOR_REVIEW"}, "Version is not an editable submission"
locale = only([x for x in get(f"appStoreVersions/{vid}/appStoreVersionLocalizations") if x["attributes"]["locale"] in ("ko", "ko-KR")], "Korean localization")
lid = locale["id"]
lib = get(f"apps/{APP}/assetLibrary")["id"]

# Validate real captures before any writes. RGB conversion discards transparency, not UI.
images = []
for device, dimensions in LAYOUTS.items():
    small = []
    for n, scene in enumerate(("library", "reader", "settings"), 1):
        name = f"{device}-{n:02d}-{scene}.png"
        path = Path("store-screenshots") / name
        with Image.open(path) as original:
            assert original.size in dimensions, f"{name}: wrong dimensions {original.size}"
            im = original.convert("RGB")
        thumb = im.resize((128, 128))
        assert max(ImageStat.Stat(thumb).stddev) > 15, f"{name}: blank or near-uniform screenshot"
        for prev in small:
            assert sum(ImageStat.Stat(ImageChops.difference(thumb, prev)).mean) > 5, f"{name}: duplicate screen"
        small.append(thumb)
        stream = io.BytesIO()
        im.save(stream, format="PNG", optimize=True)
        blob = stream.getvalue()
        ref = "Jane 1.0 " + name + " " + hashlib.sha256(blob).hexdigest()[:12]
        images.append((device, name, im.size, blob, ref))
print("All six native screenshots passed dimension and distinctness checks.", flush=True)

refdata = only(get("appAssetLibraryRefData", {"filter[features]": "APP_STORE_VERSIONS"}), "reference catalog")["attributes"]
feature = only([f for f in refdata["features"] if f["featureId"] == "APP_STORE_VERSIONS"], "version feature")
policy = only([p for p in feature["placementPolicies"] if p["placementType"] == "APP_SCREENSHOT"], "screenshot policy")
allowed = {g for lim in policy["groupLimits"] if lim["maxCount"] >= 3 for g in lim["groupIds"]}
ptype = only([p for p in refdata["placementTypes"] if p["placementTypeId"] == "APP_SCREENSHOT"], "screenshot type")
assert "APP_SCREENSHOTS_AND_PREVIEWS" in ptype["acceptsAssetCategories"]
mapping = {m["placementGroupId"]: set(m["specs"]) for m in ptype["specMappings"]}
groups = {g["placementProfileGroupId"]: g for g in refdata["placementProfileGroups"]}
displays = {d["displayClassId"]:d for d in refdata["displayClasses"]}

def spec_and_group(device, size):
    w,h = size
    specs = {s["specId"] for s in refdata["imageSpecs"] if s["dimensions"]["minWidth"] == s["dimensions"]["maxWidth"] == w and s["dimensions"]["minHeight"] == s["dimensions"]["maxHeight"] == h and "APP_SCREENSHOT" in s["compatiblePlacementTypes"] and ".png" in s["fileExtensions"]}
    candidates = []
    for g, specids in mapping.items():
        if g not in allowed or not specs.intersection(specids): continue
        d = displays[groups[g]["displayClassId"]]
        if device == "iphone" and d["deviceFamily"] == "IPHONE" and "DYNAMIC_ISLAND" in g and "MEDIUM" in g:
            candidates.append(g)
        if device == "ipad" and ("IPAD" in g.upper() or "IPAD" in d.get("deviceFamily", "").upper()):
            candidates.append(g)
    # Apple accepts 2064x2752 only for the 13-inch iPad group; the display
    # catalog can call that group 12.9-inch or report its screen size differently.
    if device == "ipad" and len(candidates) > 1:
        preferred = [g for g in candidates if any(marker in g.upper() for marker in ("13_INCH", "13INCH", "13_PROFILE", "12_9", "12.9", "LARGE"))]
        if len(preferred) == 1:
            candidates = preferred
    print(f"{device} {w}x{h} matches {candidates}; exact compatible groups: {[g for g, s in mapping.items() if g in allowed and specs.intersection(s)]}", flush=True)
    g = only(candidates, f"{device} placement group")
    return specs.intersection(mapping[g]), g

resolved = [(device, name, size, blob, ref, *spec_and_group(device,size)) for device,name,size,blob,ref in images]
for device in LAYOUTS:
    print(f"{device}: {next(x[-1] for x in resolved if x[0]==device)}", flush=True)

# Reuse exact prior uploads; never replace or delete unrelated images.
def list_placements(group):
    return get(f"appStoreVersionLocalizations/{lid}/placements", {"filter[placementType]":"APP_SCREENSHOT","filter[placementGroup]":group,"include":"image","limit":50})

for device in LAYOUTS:
    group = next(x[-1] for x in resolved if x[0]==device)
    expected_refs = {x[4] for x in resolved if x[0]==device}
    existing = list_placements(group)
    for placement in existing:
        imageid = placement.get("relationships",{}).get("image",{}).get("data",{}).get("id")
        assert imageid, "Existing placement cannot be identified; not replacing it."
        asset = get(f"appAssetLibraryImages/{imageid}")
        assert asset["attributes"].get("referenceName") in expected_refs, "Unrelated screenshot exists; not modifying it."

for device, name, size, blob, ref, specs, group in resolved:
    assets = get(f"appAssetLibraries/{lib}/images", {"filter[referenceName]":ref,"limit":50})
    if assets:
        asset = only(assets, ref)
    else:
        assert state(get(f"appStoreVersions/{vid}")) == "PREPARE_FOR_SUBMISSION"
        asset = new("appAssetLibraryImages", {"fileName":name,"fileSize":len(blob),"category":"APP_SCREENSHOTS_AND_PREVIEWS","referenceName":ref}, {"assetLibrary":rel("appAssetLibraries",lib)})
    aid = asset["id"]
    attrs = asset["attributes"]
    if attrs["state"] == "AWAITING_UPLOAD":
        for op in attrs["uploadOperations"]:
            assert op["url"].startswith("https://")
            chunk = blob[op["offset"]:op["offset"]+op["length"]]
            assert len(chunk) == op["length"]
            up = requests.request(op["method"],op["url"],data=chunk,headers={h["name"]:h["value"] for h in op["requestHeaders"]},timeout=90,allow_redirects=False)
            if not up.ok: raise RuntimeError(f"Screenshot transfer failed: HTTP {up.status_code}")
        patch("appAssetLibraryImages", aid, {"uploaded":True})
    for _ in range(60):
        attrs = get(f"appAssetLibraryImages/{aid}")["attributes"]
        if attrs["state"] in ("PREPARE_FOR_SUBMISSION","READY_FOR_REVIEW","APPROVED"): break
        assert attrs["state"] != "FAILED", f"{name}: Apple processing failed"
        time.sleep(5)
    else: raise RuntimeError(f"{name}: Apple image processing timeout")
    assert attrs["specId"] in specs, f"{name}: unexpected Apple spec"
    existing = list_placements(group)
    if not any(p.get("relationships",{}).get("image",{}).get("data",{}).get("id")==aid for p in existing):
        assert state(get(f"appStoreVersions/{vid}")) == "PREPARE_FOR_SUBMISSION"
        new("appAssetLibraryPlacements", {"placementType":"APP_SCREENSHOT","placementGroup":group},{"image":rel("appAssetLibraryImages",aid),"appStoreVersionLocalization":rel("appStoreVersionLocalizations",lid)})
    print(f"Placed {name}", flush=True)

for device in LAYOUTS:
    group = next(x[-1] for x in resolved if x[0]==device)
    for attempt in range(60):
        places = list_placements(group)
        assert len(places) == 3, f"{device}: expected three placements"
        statuses = [p["attributes"]["state"] for p in places]
        if attempt == 0 or attempt % 6 == 0:
            print(f"{device} placement states: {statuses}", flush=True)
        assert "FAILED" not in statuses, f"{device}: placement failed"
        if all(s in ("ACTIVE","PARENT_PREPARE_FOR_SUBMISSION","PARENT_READY_FOR_REVIEW","PARENT_APPROVED") for s in statuses):
            break
        assert all(s in ("ACTIVE", "ASSET_PROCESSING") or s.startswith("PARENT_") for s in statuses), f"Unexpected placement states: {statuses}"
        time.sleep(5)
    else:
        raise RuntimeError(f"{device}: placement processing timed out: {statuses}")
print("Verified all six screenshot placements.", flush=True)

# Submit only the existing, approved build and Korean listing. Never submit other items.
version = get(f"appStoreVersions/{vid}")
assert version["attributes"]["releaseType"] == "AFTER_APPROVAL"
if state(version) in STATES_DONE:
    print("Already submitted.")
    raise SystemExit(0)
drafts = [s for s in get(f"apps/{APP}/reviewSubmissions", {"limit":50}) if s["attributes"].get("state") == "READY_FOR_REVIEW" and s["attributes"].get("platform") == "IOS"]
if drafts:
    draft = only(drafts, "existing iOS review draft")
    items = get(f"reviewSubmissions/{draft['id']}/items", {"include":"appStoreVersion","limit":50})
    assert len(items) == 1 and items[0].get("relationships",{}).get("appStoreVersion",{}).get("data",{}).get("id") == vid, "Review draft has unrelated items"
else:
    assert state(version) == "PREPARE_FOR_SUBMISSION"
    draft = new("reviewSubmissions", {"platform":"IOS"},{"app":rel("apps",APP)})
    new("reviewSubmissionItems", relationships={"reviewSubmission":rel("reviewSubmissions",draft["id"]),"appStoreVersion":rel("appStoreVersions",vid)})
patch("reviewSubmissions",draft["id"],{"submitted":True})
for _ in range(15):
    v = get(f"appStoreVersions/{vid}")
    if state(v) in STATES_DONE:
        print(f"APPLE REVIEW SUBMITTED: {state(v)}; automatic release is enabled.", flush=True)
        break
    time.sleep(4)
else:
    raise RuntimeError("Submission request sent but App Store version status not yet confirmed.")
