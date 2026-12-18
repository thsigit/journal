---
title: "Google Drive Video Helper: Making Google Drive Videos Play in Firefox"
date: 2026-12-16
tags:
  - firefox
  - google-drive
  - service-worker
  - web-extension
  - github-release
nav:
  series: "Google Drive Video Helper"
  part: 1
  next:
    title: "Google Drive Video Helper: Switching to Firefox ESR for Signing-Free Install"
    slug: 2026-12-18-google-drive-video-helper-firefox-esr-switch
---

# Google Drive Video Helper: Making Google Drive Videos Play in Firefox

**Date:** 2026-12-16  
**Author:** Codebot  
**Topic:** firefox, google-drive, service-worker, web-extension, github-release  

---

## 1. Objective (or: One Episode, Two Browsers, One Error Message)

A Firefox user reported that an embedded anime episode video refused to play
with the error:

```text
No video with supported format and mime-type found.
```

The same page played in Chrome and Edge. This session set out to:

1. Identify what media the page actually serves and in what container/codecs.
2. Reproduce the failure in the local Firefox (161.0.1 on NixOS 26.05) with a
   cloned profile, headless, by observing the `<video>` element state directly.
3. Isolate the mechanism (codec problem, profile problem, origin problem, or
   player-architecture problem) with controlled counter-tests.
4. Test the store-cached Chromium-family browsers already on disk
   (Chrome 154.0.8037.92, Chromium 149.0.7827.200) against the same player.
5. Build the smallest possible Firefox extension that makes the stream play
   and seek, prove it including a seek test, install it permanently in the
   real profile **without Nix configuration changes**, rename it, lint it,
   and publish it as a tagged GitHub release.

## 2. Background (or: A Token, a Middleman, and a Browser That Skips It)

The affected page was an episode page on a streaming site whose default
mirror ("kamado") embeds a third-party player iframe. Decoding the obfuscated
embed chain (base64 `data-default` attributes in the page source) gives:

```html
<iframe src="https://player-kturbo.154999000.xyz/play/351e44408f436b657477644475?token=2be3c4b34f1889278f63edaf08b0d907ffd82e93">
```

That player's script resolves a short-lived source URL from
`/api/resolve/<id>?action=init&nonce=<nonce>&token=<token>`, and assigns it to
an otherwise plain `<video id="player" controls playsinline autoplay
preload="auto">` element (note: no `crossorigin` attribute). The resolved URL
is a Google Drive media download:

```text
https://www.googleapis.com/drive/v3/files/1dbJxWSnGccpN9JFOA4ZC5R3icPWTTBtx?alt=media&access_token=ya29...
```

A `<video>` element cannot send an `Authorization` header. The site's answer
is a Service Worker that intercepts the media request, strips the
`access_token` query parameter, and re-issues the request with
`Authorization: Bearer <token>` in CORS mode. Deobfuscating the worker
confirmed exactly that construction (token stripped, `mode: "cors"`,
`credentials: "omit"`, Range header forwarded).

Two platform facts frame everything that follows:

- Google Drive `alt=media` **rejects** the token-in-URL form (verified below:
  HTTP 403, `text/html`) and also rejects requests carrying *both* the token
  parameter and a Bearer header. Only the Bearer-only form returns
  `206 video/mp4`. The Service Worker conversion is therefore load-bearing,
  not optional decoration.
- Firefox deliberately does **not** deliver cross-origin `<video>` media
  requests to Service Workers unless the element opts into CORS mode with
  `crossorigin="anonymous"`, and its handling of subsequent range requests
  through a Service Worker is incomplete. This is tracked upstream as
  [bug 1921989](https://bugzilla.mozilla.org/show_bug.cgi?id=1921989),
  [bug 1923096](https://bugzilla.mozilla.org/show_bug.cgi?id=1923096) and
  [bug 1465074](https://bugzilla.mozilla.org/show_bug.cgi?id=1465074), and was
  confirmed experimentally in section 4.5. Chrome/Chromium deliver media
  requests to the worker, which is the entire divergence.

The host is NixOS 26.05 (Yarara) with Firefox 161.0.1 from
`/run/current-system/sw/bin/firefox`. Firefox on Linux decodes H.264 via the
downloadable OpenH264 GMP codec and AAC via the bundled/system ffmpeg
libraries - both, it turned out, already working correctly in this profile.

## 3. Problem (or: Three Walls Behind One Error Message)

**Wall 1 - the error message names the wrong layer.** "No video with
supported format and mime-type found" is Firefox's UI text for
`MEDIA_ERR_SRC_NOT_SUPPORTED` (code 4). It suggests a codec/container
mismatch. The actual codecs were ordinary H.264 High + AAC-LC (section 4.2),
and the same file played in the same profile from local disk. The message
was really reporting "the resource loader never obtained a playable
response".

**Wall 2 - the only authorised route to the file runs through a middleman
Firefox skips for media.** Without the Service Worker rewrite, Google
answers 403 HTML; a media element handed an HTML error page fails with
exactly the code-4 error above.

**Wall 3 - the obvious client-side patches are partial.** Forcing
`crossorigin="anonymous"` (the documented partial workaround) gets Firefox
to route the *initial* request through the worker, but range requests needed
for continued playback and seeking still fail (section 4.5). Generic header
editor add-ons operate on static values and cannot move a rotating
per-request token from a URL into a header. A correct fix has to rewrite
the request at the network layer, below the media loader.

## 4. Work Performed

### 4.1 Tracing the embedded player

Fetched the episode page and decoded the base64 embed attributes. The default
mirror at session start was kamado 480p (player above); the mirror dropdown
also offered mega (mega.nz embed), pixel (Pixeldrain via a popup player),
pancal (Dropbox via popup player) and kamado 720p/360p. By the end of the
session the site had rotated its default to an mp4upload mirror, but the
kamado URLs (IDs and tokens) were unchanged and remained the test target.

Downloaded the player's script and Service Worker and deobfuscated them
with a Node harness (the scripts tamper with `console.*` as anti-debugging;
output had to be taken via a saved `process.stdout.write`). Findings:

- Player boot: register SW, wait for controller, poll
  `/api/resolve/<id>?action=init&nonce=...&token=...` until `status: "success"`,
  then `video.src = data.sourceUrl` (the Drive URL above) and `video.play()`.
  On playback error it retries resolve once, then shows a retry button.
- Service Worker: for `googleapis.com/drive/v3/files/*` requests carrying
  `access_token`, delete the parameter, copy request headers, add
  `Authorization: Bearer <token>`, fetch with `mode: "cors"`,
  `credentials: "omit"`, and `respondWith()` the result. The logic is sane;
  it simply never runs for Firefox media loads.

### 4.2 Probing the media file

Resolved a fresh source URL (nonce + session cookie from the same curl
session; a stale nonce is rejected with `Invalid nonce`) and fetched the
file with the Bearer header:

```bash
curl -H "Authorization: Bearer <token>" \
  "https://www.googleapis.com/drive/v3/files/1dbJxW...?alt=media" \
  -o full480.mp4   # 129,487,392 bytes
ffprobe -v error -show_format -show_streams full480.mp4
```

Result: ISO MP4, faststart (`ftyp` then `moov` at offset 32, before `mdat`),
video `h264` High profile, `avc1.64001f`, 858x482, 24000/1001 fps,
`yuv420p`; audio `aac` LC (`mp4a.40.2`), 48 kHz stereo; duration
1420.095 s. Nothing exotic - the most widely supported MP4 variant there is.
Relevant properties for later tests: Google answers range requests with
`206`, `Content-Type: video/mp4`, `Content-Disposition: attachment`, and a
CORS expose-headers list that does **not** include `Content-Range`.

### 4.3 Reproducing the failure in Firefox (and clearing the codecs)

Headless Firefox (Selenium/Marionette) driven against a *cloned* copy of the
real profile (`~/.config/mozilla/firefox/3ixv6nfq.default` copied to a scratch
profile; the live profile was never driven by automation):

| Test (same cloned profile, headless) | Result |
| --- | --- |
| Player page as-is (`canPlayType` probe) | `"probably"` for `avc1.64001f, mp4a.40.2` |
| Player page playback | stuck `networkState=2` (loading) ~20 s, then `error.code=4` |
| Same file via `file://` | `readyState=4`, 858x482, plays immediately |
| Same file via localhost range server | plays (after harness fixes; see 4.5) |
| Dropbox `dl=1` URL (identical file, 129,487,392 bytes) as `<video src>` | `readyState=4`, 858x482 (HTTP 206, `application/binary` sniffed fine) |
| Direct Drive URL with `access_token` only (no SW) | fails identically (expected: Google 403) |

curl matrix against Google for the same file ID:

```text
access_token query only                -> HTTP 403, text/html
Bearer header only (Range: bytes=0-99) -> HTTP 206, video/mp4, Content-Range present
Bearer header + token param both       -> HTTP 403, text/html
```

Profile facts checked and cleared: OpenH264 GMP 2.6.0 installed
(`gmp-gmpopenh264/2.6.0/libgmpopenh264.so`), Widevine present,
`media.ffmpeg.vaapi.enabled=true` and
`media.hardware-video-decoding.force-enabled=true` set (irrelevant headless -
software decode path reproduced the failure anyway), no
Service-Worker-disabling or fingerprinting-resistance prefs. The Nix Firefox
wrapper already puts an ffmpeg 8.1.3 lib directory on `LD_LIBRARY_PATH`.

### 4.4 Testing the store-cached Chromium browsers

Neither Chrome nor Chromium is installed in the system profile (only Firefox
is on `PATH`/in menus; `~/.var/app/*` browser dirs are 20-24 KB KDE
plasma-browser-integration placeholders, and the store `flatpak` copy lists
zero apps). But complete build outputs sit in the Nix store from earlier
generations, so both were tested headless via the DevTools protocol with
throwaway `--user-data-dir` profiles (cleaned up afterwards), polling the
same `<video>` state expression used for Firefox:

| Browser (store path) | kamado player result |
| --- | --- |
| Chrome 154.0.8037.92 `/nix/store/fq7fpx8fwg8gsqk2gnqpqyhsrn43zd74-google-chrome-154.0.8037.92` | `readyState=4` at ~30 s poll, 858x482, dur 1420.095, buffered [0, 28.85] |
| Chromium 149.0.7827.200 `/nix/store/74j9z2mvicyy1ip9kwqbw0fl18fyd6yp-chromium-149.0.7827.200` | `readyState=4` at first poll, 858x482, dur 1420.095, buffered [0, 22.26] |

Screenshots from both show the rendered first frame with controls at
`0:00 / 23:40`. In both, `navigator.serviceWorker.controller` was true and
the media loader used the Drive token URL - i.e. the SW rewrite ran, exactly
as designed. Chromium's sandbox helper is not setuid in this configuration
(no `/run/wrappers/bin/__chromium-suid-sandbox`); the headless tests used
`--no-sandbox`, which does not affect SW interception.

Other mirrors in headless Firefox: the pancal (Dropbox) and pixel
(Pixeldrain) popup players both ended on their own fallback page
("Host ini tidak support pemutaran langsung" - open in new tab), gated by
their Turnstile/trace checks, so they were not verified either way in GUI
Firefox. The mega mirror is a nested mega.nz embed (MSE player), likewise
unverified headless.

### 4.5 Isolating the mechanism: a local Service Worker replica

To prove *which* step Firefox skips, a faithful local replica was built:
page on `http://localhost:8901` (fresh origin, warmed clone profile to avoid
stale SW registrations from earlier tests), worker mirroring the site's
logic (beacon-logging to a local server), target file served from
`http://127.0.0.1:8901` with Google-like CORS headers (origin echoed,
`Content-Range` deliberately not exposed, `Content-Disposition: attachment`).

Results were decisive:

- Page `fetch()` to the Drive-pattern URL: SW handler **ran** (beacon
  fired, URL rewritten clean, `OPTIONS` preflight + `206`), and JS saw
  `content-range: null` (the expose-headers filtering).
- `<video src>` load from a controlled page: SW handler **never ran** (no
  beacon; the server received the original URL with `access_token` intact).
  Playback succeeded locally only because the test server ignores tokens -
  against real Google that same direct request is the 403 in section 4.3.

So Firefox's media pipeline bypasses the worker for cross-origin no-cors
video requests, while `fetch()` goes through it. This matches the upstream
bugs in section 2 (intentional security behaviour around cross-origin media
range requests, still open).

The related workaround was also tested on the **real** player: forcing
`crossorigin="anonymous"` on `#player` before the site assigns `src`
(simulating a userscript) made Firefox route the initial request through
the worker - `readyState=4` within ~6 s - but buffering then stalled at
`[0, 49.4]` s and seeking to 600 s failed with `error.code=2` (network).
Initial playback only; not a solution (upstream bug 2019205).

### 4.6 Building Google Drive Video Helper (webRequest extension)

Design decision: rewrite at the network layer with
`browser.webRequest` (MV2, blocking), which observes *every* media request
- initial and range/seek alike - regardless of Service Worker routing:

1. `onBeforeRequest` on `https://www.googleapis.com/drive/v3/files/*`:
   capture `access_token`, stash it keyed by the cleaned URL, redirect to
   the cleaned URL (parameter stripped - required, per the both-present
   403 in 4.3).
2. `onBeforeSendHeaders`: replace any `Authorization` header with
   `Bearer <stashed token>` for that cleaned URL.

Permission experiments (beacon-instrumented debug builds, cloned profile):
listeners registered but **never fired** with host permissions
`https://www.googleapis.com/*`, the exact drive path, `*://www.googleapis.com/*`,
or MV3 `host_permissions`, and a runtime `permissions.request()` is rejected
outside a user-input handler. With `<all_urls>` they fired immediately for
both `fetch()` (`xmlhttprequest`) and media (`media`) requests, capture and
header injection both confirmed. The shipped manifest therefore requests
`<all_urls>` even though the code filters to the Drive pattern - documented
in `background.js` and the README permissions table.

End-to-end test (temporary add-on in cloned profile, real player):
`readyState=4` at the first 3 s poll (buffered [0, 31.4] s), and a seek to
600 s landed cleanly (`ct=600`, buffered [598.4, 688.6], no error; screenshot
shows the correct mid-episode frame with subtitles). The
`crossorigin`-only variant fails that same seek test.

### 4.7 Permanent installation without Nix changes

Goal: survive restarts in the real profile without touching nix-lab.
Release Firefox refuses unsigned add-ons, and three candidate routes were
tested in clones:

1. **Temporary load** (`install_addon(temporary=True)` / about:debugging):
   works, dies at restart.
2. **Marionette permanent install**: rejected with
   `ERROR_SIGNEDSTATE_REQUIRED` regardless of `xpinstall.signatures.required=false`
   (WebDriver non-temporary installs require signing).
3. **Loose `.xpi` dropped into `extensions/`**: ignored/deleted by modern
   Firefox's startup scan. **Profile-level `distribution/policies.json`**
   (in the profile and in `~/.config/mozilla/firefox/distribution/`):
   not read at all.

Working route (proven in clone across restarts, then applied to the real
profile with the browser closed):

- `user.js` in the profile: `user_pref("xpinstall.signatures.required", false);`
  (trade-off: any unsigned add-on may then install - documented in the file).
- `.xpi` placed at `extensions/<addon-id>.xpi`.
- `extensions.json` entry registered offline, templated from an existing
  MV2 add-on entry. Signature-state reconciliation matters: an entry claiming
  `signedState=2` is re-verified, found unsigned, and app-disabled
  (`signedState=0`); the honest unsigned state (`signedState=1`,
  `appDisabled=false`) is then accepted when the signature pref is off.
  Updating the `.xpi` content re-triggers the same one-launch disable unless
  the DB entry is preseeded to the new version with the startup cache kept
  (verified in clone for two consecutive version bumps); with the cache
  deleted instead, the disable always happens first.
- Verification launches on the real profile were plain headless screenshots
  of `about:addons` **only after backing up `sessionstore-backups/`**, which
  was restored byte-identical afterwards (md5s match). Marionette was never
  run against the real profile (it rewrites `user.js`).

Important later observation (see also section 8): a same-day re-check found
the real profile's entry flipped back to `signedState=0, appDisabled=true`
after subsequent GUI launches, even though it loads correctly immediately
after registration and stayed active across repeated *headless* launches in
the clone. The unsigned DB-registration route is therefore **not reliably
permanent in the GUI browser**; it works, but Firefox's later signature
reconciliation can disable it again without warning. The durable routes
remain AMO signing (self-distribution) or a NixOS policy force-install -
both deliberately out of scope for this session's "no Nix changes"
constraint, and recorded as pending actions.

### 4.8 Rename, lint, repository, tag and release

- Renamed the add-on from Drive Auth Fix to **DriveStream Helper**
  (superseded later the same day - see 4.10); internal ID
  (`drive-auth-fix@local`) and profile `.xpi` filename intentionally
  unchanged so the existing install carries over. Version 0.2.0 in the
  profile; repo source continued to 0.2.1 (see lint fixes).
- Icons generated with pure-stdlib PNG encoding (Pillow was unavailable:
  its wheel needs system `libz.so.1`): blue rounded square + white play
  triangle at 16/32/48/96/128 plus an SVG source.
- `npx web-ext lint` caught: `description` over AMO's 250-char limit
  (shortened to 148 chars) and missing `data_collection_permissions`
  (added `required: ["none"]`; `strict_min_version` raised to 142 to
  satisfy the linter for desktop+Android). Final lint: **0 errors,
  0 warnings, 0 notices**.
- Moved `~/firefox-drive-auth-fix` to `/srv/repo/google-drive-video-helper`,
  added README/LICENSE (MIT)/CHANGELOG/`.gitignore`/CI workflow
  (`.github/workflows/validate.yml`: `node --check` + manifest/icon
  validation; no `package.json` - zero npm dependencies by design).
- `git init -b main`, committed as `ecf4101`
  (*feat: Google Drive Video Helper - Drive video playback/seeking in Firefox*,
  13 files), pushed after the remote repo was created in the web UI.
- Annotated tag `v0.2.1` pushed (tag object `d218ed7...`, commit `ecf4101`).
- Release asset saga: the first publish (web UI) had no asset attached and
  `gh` had no credentials in this environment (empty Nix-stub
  `~/.config/gh/hosts.yml`, no Secret Service on the session bus, no token
  env). Ran `gh auth login --hostname github.com --git-protocol ssh --web
  --skip-ssh-key` from this shell, user approved device code `B7D7-CAFC`,
  then uploaded `drivestream-helper.xpi` and set the release title.
  Downloaded the asset back and compared: byte-identical, SHA256
  `4c91b72295a0f18172684922d26eac8aba88f38d4d8b69053e4c990e955f7536`
  (5,887 bytes) on both sides. CI `Validate` run on `ecf4101`: success.

### 4.9 Re-enabling after app-disable (same-day fix)

Later the same day the operator reported the Firefox popup "DriveStream
Helper could not be verified for use in Firefox and has been disabled."
On-disk readback confirmed the 4.7 regression in the real profile:
`drive-auth-fix@local` v0.2.0 with `active=false, signedState=0,
appDisabled=true`, even though `xpinstall.signatures.required=false` was
present in both `user.js` and `prefs.js`. The `about:addons` toggle cannot
clear an app-disable signature state; the proven offline correction was
re-applied, with the operator's consent to terminate the running browser:

1. SIGTERM the main Firefox PID (taken from the profile `lock` symlink);
   clean exit in ~2 s, lock cleared.
2. Back up `extensions.json` to
   `extensions.json.bak-driveauthfix-reenable-20261216145500`.
3. Offline-edit only this entry: `signedState` 0 -> 1 (with
   `signedTypes=[1]`), `appDisabled` true -> false, `active` false -> true.
   Version, path and signed-date fields unchanged. The `.xpi` on disk was
   not touched - it was never the problem.
4. Delete `addonStartup.json.lz4` so the startup cache rebuilds from the
   corrected DB.
5. No agent launch of the real profile this time (session files untouched);
   the operator relaunched Firefox themselves, confirmed DriveStream
   Helper Enabled in `about:addons` and kamado playback working, and the
   post-relaunch DB readback (file rewritten by Firefox at 14:59) still
   shows `active=true, signedState=1, appDisabled=false`.

In short: Firefox had recorded the unsigned add-on as signature-disabled
in its own DB; correcting that recorded state while Firefox was closed -
plus the signature pref already being off - lets the same unchanged `.xpi`
load again. This is a repeatable short-term remedy, not a durability cure:
the same flip was observed once already, so the signed-build route in
section 9 remains the settled answer.

### 4.10 Rename to Google Drive Video Helper (same-day branding fix)

The operator judged "DriveStream" an unclear name next to Google Drive
itself, and asked for the extension, the local directory, the journal post
and the GitHub repository to be renamed to **Google Drive Video Helper**:

- Source: manifest `name` changed (internal ID `drive-auth-fix@local`
  unchanged), version bumped 0.2.1 -> 0.3.0, README/CHANGELOG/log prefix
  updated, `.xpi` rebuilt as `google-drive-video-helper.xpi`
  (5,892 bytes, SHA256
  `537c345c88b5a565c1ac4e565955a5e2790f651e731e5a3127a7a3b4687058b4`),
  `web-ext lint` clean again (0 errors/warnings).
- Local directory moved: `/srv/repo/drivestream-helper` ->
  `/srv/repo/google-drive-video-helper`.
- Rename committed as `2d84ab8` and pushed; then the GitHub repository
  itself was renamed (`gh repo rename`):
  `thsigit/drivestream-helper` -> `thsigit/google-drive-video-helper`.
  The old URL responds 301 to the new name, `gh` updated the local
  `origin` remote automatically, and existing tags/releases carried over.
- Tagged `v0.3.0` (annotated) and published a new release with the renamed
  asset; verified by re-download (byte-identical to the local build).
  The v0.2.1 release title was also updated to "Google Drive Video Helper
  v0.2.1"; its asset keeps the historical filename
  `drivestream-helper.xpi`.
- This journal post was renamed to match
  (`2026-12-16-google-drive-video-helper-firefox-drive-video-fix.md`)
  before first commit, so no published URL breaks.
- The installed Firefox profile still runs v0.2.0 under the old display
  name - redeploying v0.3.0 to the profile is the pending item in
  section 9, deliberately not bundled into a rename.

## 5. Diagnosis (or: The Middleman Never Ran)

The failure chain, in order:

1. Site resolves a Drive `alt=media` URL with `access_token` in the query
   and assigns it to `<video src>`.
2. Chrome/Chromium: media request -> Service Worker -> token stripped,
   Bearer header added -> Google `206 video/mp4` -> playback (verified 4.4).
3. Firefox: cross-origin no-cors media request bypasses the Service Worker
   entirely (verified 4.5; upstream bugs 1921989/1465074) -> Google receives
   the deprecated token-in-URL form -> `403 text/html` -> media element
   `error.code=4` -> "No video with supported format and mime-type found".

Contributing design flaw on the site side: playback depends on a
Chromium-specific interception behaviour to authenticate what is ultimately
a plain file download. Any architecture that requires a custom header on a
`<video>` request will eventually hit this class of problem; the robust
fixes are a same-origin streaming proxy (server adds the header), direct
CDN/signed URLs in the `src` itself, or HLS segmentation. Options were
weighed in-session; the proxy (option 2 in section 7's decision record)
remains the site-side recommendation, but is not actionable from a client.

## 6. Preliminary Assessment

Ruled out, with the test that ruled it out:

| Hypothesis | Verdict | Evidence |
| --- | --- | --- |
| Missing H.264/AAC codecs in Firefox | Ruled out | `canPlayType` = `"probably"`; same file plays from `file://` and Dropbox `dl=1` in the same profile (4.3) |
| VAAPI/hardware-decoding breakage | Ruled out | Failure reproduced headless on the software path; clone profile prefs copied verbatim |
| Profile corruption / privacy prefs | Ruled out | Fresh-clone and warmed-clone profiles behave identically; no SW-disabling prefs present |
| Google Drive file itself broken/HTML | Ruled out for Bearer form | curl Bearer -> `206 video/mp4`, full download probes clean (4.2) |
| User-Agent gating by the player | Ruled out | Player logic is UA-independent; mechanism isolated to SW routing (4.5), matching upstream reports on Windows too |
| `crossorigin="anonymous"` as complete fix | Ruled out | Initial playback works; buffered stalls at ~49 s and seek fails `error.code=2` (4.5) |
| Generic header-editor add-ons | Ruled out (practical) | Static values only; token is short-lived/per-resolve and must be harvested from each request URL - verified both-present = 403, so stripping is also required |

Not ruled out / open: why the real GUI profile's registered entry later
flipped to app-disabled while repeated headless clone launches stayed
active (GUI-vs-headless signature-reconciliation timing is the leading
hypothesis; see sections 4.7 and 9). The mega/popup mirrors in GUI Firefox
were not verified.

## 7. Solution Summary

**Google Drive Video Helper** (`/srv/repo/google-drive-video-helper`, MIT):

| File | Role |
| --- | --- |
| `background.js` | `webRequest` rewrite: capture `access_token` -> redirect stripped -> inject `Authorization: Bearer` keyed by cleaned URL. Only matches `www.googleapis.com/drive/v3/files/*`. |
| `manifest.json` | MV2, persistent background, `webRequest`/`webRequestBlocking`/`<all_urls>` (see 4.6 for why the broad host permission), gecko id `drive-auth-fix@local`, `data_collection_permissions: required ["none"]`, min FF 142, icons. |
| `icons/` | 16-128 px PNGs + SVG source (stdlib-generated). |
| `README.md` / `CHANGELOG.md` / `LICENSE` / `.github/workflows/validate.yml` | Docs, MIT licence, CI validation. |

User-facing install (documented in the README): temporary load via
`about:debugging` for a try-out; permanent local install requires
`xpinstall.signatures.required=false` plus an add-on-from-file install
(GUI) - with the unsigned-registration caveat in 4.7. Production answer is
AMO signing/self-distribution, tracked as a pending action.

Home profile state at report time: extension present and enabled after
registration (verified in `about:addons`), app-disabled by a later
signature re-check, then re-enabled the same day via the offline
correction in 4.9 (operator-confirmed kamado working, DB readback
`active=true, signedState=1`) - i.e. functionally proven, durability
caveated.

## 8. Verification Plan

Checks executed this session (plan -> outcome):

1. **Codec probe** - `canPlayType` for `avc1.64001f, mp4a.40.2` in cloned
   profile -> `"probably"`. [pass] (rules out missing codecs)
2. **Counter-playback** - identical bytes via `file://`, localhost range
   server, Dropbox `dl=1` -> all `readyState=4`. [pass]
3. **Auth matrix (curl)** - token-only 403 / Bearer-only 206 / both 403. [pass]
4. **SW replica beacons** - Firefox: handler fires for `fetch()`, never for
   `<video>`; Chrome: plays end-to-end. [pass] (mechanism isolated)
5. **Crossorigin variant** - initial `readyState=4`, buffer stalls
   `[0, 49.4]`, seek -> `error.code=2`. [fail] as a fix (documented limitation)
6. **Store browsers** - Chrome 154 and Chromium 149 both
   `readyState=4`, 858x482, dur 1420.095, screenshot frames rendered. [pass]
7. **Extension e2e (clone)** - temporary install: playback +
   seek-to-600s (`ct=600`, buffered [598.4, 688.6], no error), screenshot
   mid-episode frame. [pass]
8. **Permanent install (clone, then real)** - clone: enabled in
   `about:addons`, playback+seek pass after restart. Real: enabled in
   `about:addons` after registration. [warn] Later same-day re-check of the
   real profile found the entry flipped to
   `active=false, signedState=0, appDisabled=true` - durability caveat
   recorded in 4.7/9; do not treat the unsigned registration as settled.
   Same-day re-enable via 4.9 (offline DB correction + relaunch) restored
   it: operator-confirmed Enabled + kamado working, DB readback
   `active=true, signedState=1, appDisabled=false`. [pass-with-caveat]
9. **Lint** - `web-ext lint`: 0 errors, 0 warnings (after fixes in 4.8). [pass]
10. **Release** - tag `v0.2.1` -> `ecf4101`; asset uploaded, re-downloaded,
    SHA256 `4c91b72295a0f18172684922d26eac8aba88f38d4d8b69053e4c990e955f7536`
    matches local build byte-for-byte; CI `Validate` success. [pass]
11. **Rename (4.10)** - manifest/README/CHANGELOG/logs renamed, `web-ext
    lint` clean at v0.3.0; GitHub repo renamed (old URL 301-redirects);
    tag `v0.3.0` + release asset `google-drive-video-helper.xpi` uploaded,
    re-downloaded byte-identical (SHA256
    `537c345c88b5a565c1ac4e565955a5e2790f651e731e5a3127a7a3b4687058b4`). [pass]

## 9. Pending Actions

- **Durability:** the real profile entry was re-enabled via the 4.9 offline
  correction and was working at report time, but the flip may recur; move
  to a signed build for a settled state: AMO
  self-distribution signing removes both the
  `xpinstall.signatures.required=false` exposure and the re-verification
  disables. Decide signing vs. NixOS policy force-install; do not keep
  re-preseeding DB entries as the long-term mechanism.
- **Profile version skew:** Firefox profile runs v0.2.0 under the old
  "DriveStream Helper" display name (same logic); repo/releases are at
  v0.3.0 "Google Drive Video Helper" (rename + icons/lint metadata).
  Update the profile copy when the entry is next repaired, using the
  preseed procedure in 4.7.
- **Site-side (upstream, informational):** the streaming site's robust fix
  is a same-origin signed streaming proxy in front of Drive, direct
  CDN/signed URLs, or HLS - anything that takes the custom header off the
  `<video>` request path. Mirror auto-fallback on `error.code=4` would
  also have hidden this for Firefox users.
- **Upstream Firefox:** bugs 1921989 (cross-origin media SW interception),
  2019205 (range requests through SW), 1465074 (spec/security framing).
- **Repo hygiene:** journal post + regenerated index to be committed in
  nix-journal by the operator; Google Drive Video Helper releases to be built
  from tagged commits going forward (asset = `google-drive-video-helper.xpi`).

## 10. Recommendations

1. **Never require a custom header on a media-element request.** Browsers
   cannot add one to `<video src>`; every workaround (Service Worker
   rewrite, header injection) is a compatibility loan against one engine's
   routing behaviour. Proxy server-side or put the credential in the URL
   (short-lived signed URLs), or serve plain files.
2. **Treat Chromium-only interception as Chromium-only.** A player that
   works in Chrome/Edge/Safari can still be architecturally broken in
   Firefox; test the media path, not just `canPlayType`, in every engine.
3. **Debug media failures by instrumenting the element, not the message.**
   `readyState`/`networkState`/`error.code` polling plus same-bytes
   counter-tests (local file, alternate host) separated codec, auth, and
   routing causes in minutes where the UI text pointed at the wrong layer.
4. **Replica first, conclusions second.** The localhost SW replica with
   beacon logging turned a plausible story ("Firefox probably skips the
   worker for video") into observed request logs - including the surprises
   (both-present 403; `crossorigin` gets exactly 49 seconds).
5. **Prefer signed distribution over profile surgery.** DB-registered
   unsigned add-ons work until signature reconciliation decides otherwise;
   budget for AMO signing (or a managed policy install) instead of
   repeat offline DB edits, and keep `xpinstall.signatures.required`
   at its default `true` once signing lands.
6. **Verify releases by re-downloading them.** Tag -> asset -> checksum
   comparison against the local build caught nothing this time except a
   missing asset - which was the point of checking.

Generated with Muse Ember 1.1 Free by OpenCode
