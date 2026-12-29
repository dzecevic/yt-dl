# Plan

Status: **ready_for_implement**

Goal: implement Priority 6 of `ROADMAP.md` — fix downloads failing due to YouTube's SABR-only streaming rollout by generating real PO tokens locally via the `bgutil-ytdlp-pot-provider` plugin in script mode.

## Scope (Priority 6) — T-008: Local PO-token generation via bgutil script mode

- Problem: even with Priority 4's `player_client` ordering (`android`, `ios`, `tv`, `web`), some downloads now fail with `WARNING: ... Some android/ios client https formats have been skipped as they are missing a URL. YouTube may have enabled the SABR-only streaming experiment ...`, ending in `ERROR: [youtube] <id>: The page needs to be reloaded.` YouTube's SABR rollout increasingly requires a valid GVS PO Token even for the non-`web` clients Priority 4 relies on, and yt-dlp cannot mint one on its own.
- Fix: integrate the `bgutil-ytdlp-pot-provider` yt-dlp plugin (PyPI package, confirmed current release `2.0.2`) in **script mode** — a per-call POT-generation script, not the always-on HTTP server mode — so no new long-running process or container is introduced:
  - Confirmed via the upstream README: script mode requires either Node.js **or** Deno on `PATH` ("just make sure either `node` or `deno` is available in your PATH"); Deno is officially supported, not just Node. The Dockerfile already installs Deno for Priority 3, so **no new JS runtime needs to be added** — the existing Deno install is reused for both yt-dlp's own JS deciphering and the POT-provider script.
  - Build-time setup, pinned to release `2.0.2` for reproducibility (no network fetch at request time):
    1. Download and extract the `2.0.2` release tarball of `Brainicism/bgutil-ytdlp-pot-provider` into `/opt/bgutil-ytdlp-pot-provider` in the image.
    2. `cd /opt/bgutil-ytdlp-pot-provider/server && deno install --allow-scripts=npm:canvas --frozen` to set up the script's dependencies via Deno (per the upstream Deno setup path), at build time.
  - `pip install bgutil-ytdlp-pot-provider` (add to `requirements.txt`) so the plugin's yt-dlp entry point is registered automatically — no extra plugin-dir configuration needed.
  - Configure yt-dlp's shared `ydl_opts["extractor_args"]` in `app.py` (currently only keyed by `"youtube"`, line ~326) to also include the `youtubepot-bgutilscript` extractor key pointing at the installed script's `server_home`:
    ```python
    "extractor_args": {
        "youtube": {"player_client": ["android", "ios", "tv", "web"]},
        "youtubepot-bgutilscript": {"server_home": ["/opt/bgutil-ytdlp-pot-provider/server"]},
    },
    ```
    (Confirm the exact value type — string vs single-item list — against the installed plugin version's argument parsing at implementation time; yt-dlp `extractor_args` values are generally lists of strings.)
  - Keep the existing `player_client` ordering from Priority 4 unchanged for this task; only revisit it if live testing shows a different order is now preferable with real PO tokens available (note any such change in the implementation handoff, but it is not required for this task's acceptance criteria).
- Still single-container, no external dependencies beyond Docker, no persistent background service/server process for token generation — this is the in-container script-mode path only; a standalone always-on provider service/container remains out of scope per `ROADMAP.md`.

### Files to change (T-008)

- `Dockerfile` — add the build step(s) to fetch/extract the pinned `bgutil-ytdlp-pot-provider` `2.0.2` release into `/opt/bgutil-ytdlp-pot-provider` and run `deno install --allow-scripts=npm:canvas --frozen` in its `server/` directory, reusing the already-installed Deno binary. No new apt packages should be needed (`curl`/`unzip` or `tar` already present); use whichever extraction tool is already available or add the minimal one required.
- `requirements.txt` — add `bgutil-ytdlp-pot-provider` (pinned to the version matching the extracted release, e.g. `bgutil-ytdlp-pot-provider==2.0.2`, confirmed against the actual published PyPI version at implementation time).
- `app.py` — extend the shared `ydl_opts["extractor_args"]` dict with the `youtubepot-bgutilscript: {"server_home": [...]}` entry pointing at the in-image script path.
- `README.md` — update the "Build" section: document that the image also sets up the `bgutil-ytdlp-pot-provider` script-mode PO-token generator (reusing the existing Deno runtime, no always-on server), why it's needed (YouTube's SABR rollout requiring GVS PO tokens even on non-web player clients), and that it runs per-download rather than as a persistent service.

### Validation (T-008)

- `python -m py_compile app.py`
- `docker build -t yt-dl .` — must exit 0.
- `docker run --rm -d -p 8080:8080 --name yt-dl-test yt-dl`, then `docker exec yt-dl-test deno --version` (still present) and confirm the provider script files exist at `/opt/bgutil-ytdlp-pot-provider/server` inside the image (e.g. `docker exec yt-dl-test ls /opt/bgutil-ytdlp-pot-provider/server`).
- Live check: re-run a download of the video URL that previously failed with `The page needs to be reloaded` / `SABR-only streaming experiment` (the reported `4bMOTTJqGgM` case) through the running container, and confirm it now succeeds and delivers a file.
- Inspect `docker logs` during that download and confirm no SABR-only-experiment format-skipping warning blocks extraction for that video, and that a PO token is generated/used (yt-dlp debug/verbose output or the absence of the prior error is sufficient evidence; exact log phrasing depends on the installed yt-dlp/plugin versions).
- Regression spot-check: re-run one plain MP3 download, one plain Video download, and one `video720` download (non-playlist) and confirm they still succeed with progress bar + correct filename, unaffected by the new extractor_args entry.
- Negative check: confirm a deliberately invalid URL still returns the existing clean UI error path with no server crash (no new failure mode introduced by the POT-provider integration).

## Acceptance Criteria

(from `ROADMAP.md` Priority 6 — see that section for full text)

- `docker build` still completes without errors after adding the PO-token provider plugin and reusing the existing Deno runtime.
- A previously `SABR-only streaming experiment` / `The page needs to be reloaded` failing video now downloads successfully.
- Server logs no longer show the SABR-only-experiment warning blocking extraction for that video.
- Existing Priority 1-5 behavior (single-video-from-playlist, progress bar, filename sanitization, Deno JS runtime, player client ordering, 720p mode) is unaffected.
- If PO token generation itself fails for a given video, the existing error-handling path still surfaces a clear error in the UI with no server crash.

## Validation (combined)

```bash
python -m py_compile app.py
docker build -t yt-dl .
docker run --rm -d -p 8080:8080 --name yt-dl-test yt-dl
sleep 3
docker exec yt-dl-test deno --version
docker exec yt-dl-test ls /opt/bgutil-ytdlp-pot-provider/server
curl -sf http://localhost:8080/ | grep -q "Download MP3"
docker stop yt-dl-test
```

Live download checks (previously-failing SABR/PO-token URL now succeeding, log warning gone, MP3/Video/720p/playlist/error-path regressions) are performed manually/by the reviewer against real YouTube URLs, consistent with how prior tasks were validated — no new automated test framework is introduced.

---

# Previous Plan (Priority 4 + Priority 5 — completed, kept for reference)

Goal: implement Priority 4 (player-client fallback for PO Token / 429 failures) and Priority 5 (720p video download option) of `ROADMAP.md`.

## Scope (Priority 4) — T-006: Prefer non-web player clients

- Problem: after T-005, some downloads now fail via a different path: `HTTP Error 429: Too Many Requests` fetching the webpage, then `Unable to fetch GVS PO Token for web client: Missing required Visitor Data`, ending in `This video is not available`. The `web` client increasingly requires a PO Token yt-dlp can't generate, and is more exposed to IP-based rate limiting.
- Fix: add `extractor_args: {"youtube": {"player_client": ["android", "ios", "tv", "web"]}}` (or the current yt-dlp-recommended ordering) to the shared `ydl_opts` in `app.py` (same dict built at line ~317, alongside `js_runtimes`/`remote_components`), so yt-dlp tries clients that don't strictly require a PO Token first, and only falls back to `web` last.
- This applies uniformly to both `mp3` and `video` (and the new `video720` from Priority 5) modes since it's set on the shared `ydl_opts` before the per-mode `format`/`postprocessors` update.
- No new error-handling paths are needed: if every client fails, the existing `run_job` try/except already marks the job `status="error"` and the UI already surfaces that.

### Files to change (T-006)

- `app.py` — add the `extractor_args` `player_client` ordering to the shared `ydl_opts` dict.
- `README.md` — document that the app tries multiple YouTube player clients (`android`, `ios`, `tv`, then `web`) to avoid PO-Token/rate-limit failures on the `web` client, and that this is a best-effort mitigation that may need retuning as YouTube changes its anti-bot behavior.

### Validation (T-006)

- `python -m py_compile app.py`
- `docker build -t yt-dl .` — must exit 0.
- Live check: re-run a download of a video URL that previously failed with `Missing required Visitor Data` / `This video is not available` (e.g. the reported `LV-NXucnyrc` case) through the running container, and confirm it now succeeds.
- Inspect `docker logs` during that download and confirm an alternate client (`android`/`ios`/`tv`) is used and the job completes without the PO-Token warning blocking it.
- Regression spot-check: re-run one plain MP3 download and one plain Video download (non-playlist) and confirm they still succeed with progress bar + correct filename, unaffected by the client-ordering change.

## Scope (Priority 5) — T-007: Add a "Download Video 720p" option

- Add a third mode, `video720`, alongside the existing `mp3`/`video` modes, both server-side and in the UI.
- Server-side (`app.py`):
  - Extend the `mode` type from `Literal["mp3", "video"]` to `Literal["mp3", "video", "video720"]` everywhere it's declared: the `/download` route's `Form(...)` parameter and `JobState.mode`.
  - In the `if mode == "mp3": ... else: ...` branch that sets `format`/`merge_output_format`, add a branch for `video720`:
    ```python
    elif mode == "video720":
        ydl_opts.update(
            {
                "format": "bestvideo[height<=720]+bestaudio/best[height<=720]",
                "merge_output_format": "mp4",
            }
        )
    else:  # "video"
        ydl_opts.update({"format": "bestvideo+bestaudio/best", "merge_output_format": "mp4"})
    ```
  - No changes needed to `sanitize_filename`, the job store, `progress_hook`, or the `/progress`/`/download/{job_id}/file` endpoints — they're mode-agnostic already.
- Frontend (inline HTML/JS in `app.py`):
  - Add a third button next to the existing two: `<button type="button" onclick="downloadFile('video720')">Download Video 720p</button>`.

### Files to change (T-007)

- `app.py` — extend the `mode` `Literal` type (route param + `JobState`), add the `video720` format-selection branch, add the third HTML button.
- `README.md` — document the new **Download Video 720p** button.

### Validation (T-007)

- `python -m py_compile app.py`
- `docker build -t yt-dl .` — must exit 0.
- Live check: click **Download Video 720p** on a video known to have >720p streams available; inspect the delivered file's video resolution (e.g. via `ffprobe`) and confirm it is ≤720p.
- Live check: click **Download Video 720p** on a video whose best quality is below 720p (or force via a low-quality test video) and confirm the download still succeeds with no error.
- Regression spot-check: confirm **Download MP3** and **Download Video** (unrestricted) still behave exactly as before.

## Implementation Order

1. T-006 first (player-client fallback).
2. T-007 second (720p mode).

## Validation (both tasks, combined)

```bash
python -m py_compile app.py
docker build -t yt-dl .
docker run --rm -d -p 8080:8080 --name yt-dl-test yt-dl
sleep 3
curl -sf http://localhost:8080/ | grep -q "Download Video 720p"
docker stop yt-dl-test
```

Live download checks (PO-Token/429 recovery, 720p resolution cap + fallback, MP3/Video regressions) are performed manually/by the reviewer against real YouTube URLs, consistent with how prior tasks were validated — no new automated test framework is introduced.

---

# Previous Plan (Priority 3 — completed, kept for reference)

Goal: implement Priority 3 of `ROADMAP.md` — fix downloads failing with a false `This video is not available` error caused by yt-dlp having no JavaScript runtime available in the container.

## Scope (Priority 3)

- **T-005 — Install Deno as yt-dlp's JS runtime**: add Deno to the `Dockerfile`, point yt-dlp at it explicitly via `ydl_opts`, allow retrieval of official GitHub-hosted EJS challenge-solver scripts, verify the missing-runtime warning disappears, and document the dependency in `README.md`.

## Acceptance Criteria

(from `ROADMAP.md` Priority 3 — see that section for full text)

## Validation (Priority 3)

```bash
python -m py_compile app.py
docker build -t yt-dl .
docker run --rm -d -p 8080:8080 --name yt-dl-test yt-dl
sleep 3
docker exec yt-dl-test deno --version
curl -sf http://localhost:8080/ | grep -q "Download MP3"
docker stop yt-dl-test
```

---

# Previous Plan (Priority 2 — completed, kept for reference)

Goal: implement Priority 2 of `ROADMAP.md` — single-video-only downloads from playlist links, correctly-named output files, and a live progress bar in the browser UI.

## Scope

- **T-003 — Single video from playlist links + correct filenames**: `noplaylist: True`, `sanitize_filename` helper, `Content-Disposition`-based frontend filename fix.
- **T-004 — Background job + live progress bar**: `POST /download` + `GET /progress/{job_id}` + `GET /download/{job_id}/file`, in-memory job store, yt-dlp `progress_hooks`, frontend polling + progress bar UI.

## Acceptance Criteria

(from `ROADMAP.md` Priority 2 — see that section for full text)

## Validation (both phases)

```bash
python -m py_compile app.py
docker build -t yt-dl .
docker run --rm -d -p 8080:8080 --name yt-dl-test yt-dl
sleep 3
curl -sf http://localhost:8080/ | grep -q "Download MP3"
docker stop yt-dl-test
```

Live download checks (MP3, Video, playlist-link-single-video, progress bar behavior, filename correctness, error path) are performed manually/by the reviewer against a real YouTube URL, consistent with how T-001/T-002 were validated — no new automated test framework is introduced.
