"""SpotDL-style Spotify metadata -> YouTube audio match -> yt-dlp download.

Spotify supplies track metadata only. This module searches public audio results,
scores candidates against the selected Spotify track, then downloads the chosen
audio stream through the app's embedded yt-dlp runtime.
"""
from __future__ import annotations

import difflib
import json
import os
import re
import traceback
from typing import Any
from urllib.parse import quote_plus

from yt_dlp import YoutubeDL

_FORBIDDEN = (
    "live", "remix", "remaster", "slowed", "reverb", "instrumental",
    "karaoke", "cover", "8d audio", "bass boosted",
)


def _normalise(value: str) -> str:
    value = value.casefold()
    value = re.sub(r"\[[^\]]*\]|\([^)]*\)", " ", value)
    value = re.sub(r"[^a-z0-9]+", " ", value)
    return " ".join(value.split())


def _candidate_title(raw_title: str, artists: list[str]) -> str:
    value = raw_title.casefold()
    # Remove common upload labels without discarding meaningful title words.
    value = re.sub(
        r"\\s*[-|]\\s*(official\\s+)?(music\\s+)?(video|audio|lyrics?|visuali[sz]er)(\\s+video)?\\s*$",
        " ",
        value,
        flags=re.IGNORECASE,
    )
    normalised = _normalise(value)
    for artist in artists:
        artist_name = _normalise(artist)
        if artist_name and normalised.startswith(artist_name + " "):
            normalised = normalised[len(artist_name):].strip()
        if artist_name and normalised.endswith(" " + artist_name):
            normalised = normalised[:-len(artist_name)].strip()
    return normalised


def _match_details(track: dict[str, Any], result: dict[str, Any]) -> tuple[float, bool, str]:
    wanted_title = _normalise(str(track.get("title", "")))
    wanted_artists = [_normalise(a) for a in track.get("artists", []) if _normalise(a)]
    raw_candidate_title = str(result.get("title") or "")
    candidate_title = _candidate_title(raw_candidate_title, [str(a) for a in track.get("artists", [])])
    candidate_title_all_words = re.sub(r"[^a-z0-9]+", " ", raw_candidate_title.casefold()).strip()
    candidate_artist = _normalise(str(result.get("channel") or result.get("uploader") or ""))

    title_score = difflib.SequenceMatcher(None, wanted_title, candidate_title).ratio()
    artist_match = any(
        artist == candidate_artist
        or (artist and candidate_artist and (artist in candidate_artist or candidate_artist in artist))
        or (artist and re.search(r"\\b" + re.escape(artist) + r"\\b", candidate_title_all_words))
        for artist in wanted_artists
    )

    expected_duration = max(0, int(track.get("duration_seconds") or 0))
    actual_duration = max(0, int(result.get("duration") or 0))
    duration_delta = abs(expected_duration - actual_duration) if expected_duration and actual_duration else 10**9
    duration_tolerance = max(12, int(expected_duration * 0.06))
    duration_match = duration_delta <= duration_tolerance

    forbidden_match = any(
        re.search(r"\\b" + re.escape(word) + r"\\b", candidate_title_all_words)
        for word in _FORBIDDEN
    )
    valid = (
        title_score >= 0.88
        and artist_match
        and duration_match
        and not forbidden_match
        and bool(result.get("id"))
    )
    score = title_score * 0.55 + (0.30 if artist_match else 0.0) + (
        0.15 if duration_match else 0.0
    )
    return score, valid, (
        f"title={title_score:.2f}, artist_match={artist_match}, "
        f"duration_delta={duration_delta}s (allowed {duration_tolerance}s), "
        f"forbidden_variant={forbidden_match}"
    )


def _score(track: dict[str, Any], result: dict[str, Any]) -> float:
    return _match_details(track, result)[0]


def download_spotify_track(
    track: dict[str, Any], output_dir: str, status_file: str
) -> dict[str, Any]:
    """Find the closest audio match and download the lowest available audio tier."""
    os.makedirs(output_dir, exist_ok=True)

    def write_status(message: str) -> None:
        try:
            with open(status_file, "w", encoding="utf-8") as stream:
                json.dump({"status": message}, stream)
        except OSError:
            pass

    title = str(track.get("title") or "").strip()
    artists = [str(a).strip() for a in track.get("artists", []) if str(a).strip()]
    if not title or not artists:
        raise ValueError("The selected Spotify track is missing its title or artist.")

    query = " ".join([title, *artists])
    search_options = {
        "quiet": True,
        "no_warnings": True,
        "skip_download": True,
        "extract_flat": True,
        "noplaylist": True,
    }

    # Try the music-specific Songs results first. This uses yt-dlp's supported
    # YouTube Music search URL extractor rather than relying on one legacy
    # ytsearch route. Fall back to regular YouTube search if Music is blocked.
    search_attempts = [
        (
            "YouTube Music",
            "https://music.youtube.com/search?q=" + quote_plus(query) + "#songs",
        ),
        ("YouTube", "ytsearch10:" + query),
    ]
    entries = []
    search_errors = []
    seen_ids = set()
    for provider_name, search_target in search_attempts:
        write_status("Searching " + provider_name + " for a verified audio match…")
        try:
            with YoutubeDL(search_options) as ydl:
                search = ydl.extract_info(search_target, download=False)
            provider_entries = [item for item in (search or {}).get("entries", []) if item]
            for item in provider_entries:
                item_id = item.get("id")
                if item_id and item_id not in seen_ids:
                    seen_ids.add(item_id)
                    entries.append(item)
            if not provider_entries:
                search_errors.append(provider_name + ": no results returned")
        except Exception as exc:
            search_errors.append(provider_name + ": " + str(exc))

    if not entries:
        details = " | ".join(search_errors)
        raise LookupError(
            "Could not search YouTube Music or YouTube for this track. " + details
        )

    ranked = sorted(
        ((_match_details(track, item), item) for item in entries),
        key=lambda pair: pair[0][0],
        reverse=True,
    )
    (best_score, is_valid, match_reason), best = ranked[0]
    if not is_valid:
        candidate_name = str(best.get("title") or "unknown result")
        raise LookupError(
            "No safe audio match was found. Best candidate was "
            + repr(candidate_name) + " (" + match_reason + "). "
            "The app stopped rather than saving a potentially incorrect song."
        )

    source_url = "https://www.youtube.com/watch?v=" + str(best["id"])
    safe_name = re.sub(r'[\\/:*?"<>|]+', "_", " - ".join([artists[0], title])).strip(" .")
    output_template = os.path.join(output_dir, safe_name + ".%(ext)s")

    def progress_hook(event: dict[str, Any]) -> None:
        if event.get("status") == "downloading":
            total = event.get("total_bytes") or event.get("total_bytes_estimate")
            downloaded = event.get("downloaded_bytes") or 0
            if total:
                percent = min(100, int(downloaded * 100 / total))
                write_status("Downloading audio… " + str(percent) + "%")
            else:
                write_status("Downloading audio…")
        elif event.get("status") == "finished":
            write_status("Finalizing downloaded audio…")

    write_status("Verified match: “" + str(best.get("title") or title) + "”. Downloading audio…")
    base_options = {
        "quiet": True,
        "no_warnings": True,
        "noplaylist": True,
        "format": "worstaudio[ext=m4a]/bestaudio[ext=m4a]",
        "outtmpl": output_template,
        "progress_hooks": [progress_hook],
        "overwrites": False,
        "continuedl": True,
    }

    # A 403 can be caused by a YouTube player client returning stream URLs
    # that the media CDN will not serve. Retry once using yt-dlp's maintained
    # default client set while explicitly excluding the known problematic
    # ios_downgraded client. Do not disable TLS checks or weaken certificate
    # validation to work around a media authorization response.
    download_error = None
    info = None
    ydl = None
    attempts = [
        ("default player clients", {}),
        (
            "alternate YouTube player clients",
            {"extractor_args": {"youtube": {"player_client": ["default", "-ios_downgraded"]}}},
        ),
    ]
    for attempt_index, (label, extra_options) in enumerate(attempts):
        write_status(
            "Downloading audio…" if attempt_index == 0
            else "YouTube refused the first stream (403). Retrying with alternate player clients…"
        )
        try:
            attempt_options = {**base_options, **extra_options}
            with YoutubeDL(attempt_options) as attempt_ydl:
                info = attempt_ydl.extract_info(source_url, download=True)
                ydl = attempt_ydl
            download_error = None
            break
        except Exception as exc:
            download_error = exc
            if "403" not in str(exc) or attempt_index == len(attempts) - 1:
                raise
            write_status("Retrying YouTube media request with a different player client…")

    if download_error is not None:
        raise download_error

    filepath = None
    if info:
        filepath = info.get("filepath")
        if not filepath and info.get("requested_downloads"):
            filepath = info["requested_downloads"][0].get("filepath")
        if not filepath:
            filepath = ydl.prepare_filename(info)

    if not filepath or not os.path.isfile(filepath) or os.path.getsize(filepath) <= 0:
        raise RuntimeError("yt-dlp finished without producing a usable audio file.")

    # Validate the actual extracted media duration too; search metadata alone
    # is not sufficient to guarantee that the downloaded stream is the same cut.
    expected_duration = max(0, int(track.get("duration_seconds") or 0))
    actual_duration = max(0, int(info.get("duration") or 0)) if info else 0
    tolerance = max(12, int(expected_duration * 0.06))
    if not expected_duration or not actual_duration or abs(expected_duration - actual_duration) > tolerance:
        try:
            os.remove(filepath)
        except OSError:
            pass
        raise LookupError(
            "The downloaded audio duration did not match the Spotify track "
            f"(expected {expected_duration}s, received {actual_duration}s; "
            f"allowed difference {tolerance}s). The file was discarded."
        )

    write_status("Download complete.")
    return {
        "path": filepath,
        "matched_title": str(best.get("title") or ""),
        "matched_artist": str(best.get("channel") or best.get("uploader") or ""),
        "match_score": round(best_score, 3),
        "format": str(info.get("ext") or os.path.splitext(filepath)[1].lstrip(".")),
    }
