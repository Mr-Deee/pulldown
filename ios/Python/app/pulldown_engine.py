"""The iOS download engine: yt-dlp driven from Swift (PulldownCore.swift, through PyEngine.m).

yt-dlp can't start ffmpeg on iOS (apps can't run other programs), so it only downloads here:
this module picks the formats itself, downloads the picture and sound tracks, and then joins or
converts them with ffmpeg running in-process (_pulldown.ffmpeg, which is FFmpegKit). Streams are
copied whenever the chosen file type can hold them, which takes a second; only when it can't are
they re-encoded.

Events go back to Swift as JSON through _pulldown.event(job_id, json):
  {"type": "meta", "title", "thumbnail", "site", "item", "items"}
  {"type": "progress", "fraction", "speed", "eta"}
  {"type": "processing"}               joining or converting has started
  {"type": "convert", "fraction"}      sent by PyEngine.m while ffmpeg runs
download() returns JSON: {"items": [{"title", "files": [path]}]}, {"error": message} or
{"canceled": true}.
"""

import json
import os
import re
import threading

try:
    import certifi

    # iOS Python can't see the system's certificate store.
    os.environ.setdefault("SSL_CERT_FILE", certifi.where())
except ImportError:
    pass

try:
    import _pulldown  # Provided by PyEngine.m.
except ImportError:  # Running on a Mac for testing; the test supplies its own.
    _pulldown = None

_canceled = set()
_converting = None
_lock = threading.Lock()

VIDEO_TYPES = ("mp4", "mov", "mkv", "webm", "avi", "original")
AUDIO_TYPES = ("mp3", "m4a", "opus", "wav", "flac", "ogg", "original")

# What each file type can hold without re-encoding. None means anything.
VIDEO_FITS = {
    "mp4": ("h264", "hevc"),  # Photos and every phone play these; VP9/AV1 in MP4 often don't.
    "mov": ("h264", "hevc"),
    "avi": ("h264",),
    "webm": ("vp9", "av1", "vp8"),
    "mkv": None,
    "original": None,
}
AUDIO_FITS = {
    "mp4": ("aac",),
    "mov": ("aac",),
    "avi": ("mp3",),
    "webm": ("opus", "vorbis"),
    "mkv": None,
    "original": None,
    "mp3": ("mp3",),
    "m4a": ("aac",),
    "opus": ("opus",),
    "ogg": ("vorbis",),
    "wav": (),
    "flac": (),
}
# What to download when a site offers a choice: codecs that need no re-encoding come first.
VIDEO_WANTS = {k: v for k, v in VIDEO_FITS.items()}
AUDIO_WANTS = dict(AUDIO_FITS, wav=None, flac=None, mp3=None)  # These are always encoded anyway.


class Canceled(Exception):
    pass


def version():
    from yt_dlp.version import __version__

    return __version__


def cancel(job_id):
    with _lock:
        _canceled.add(job_id)
        converting = _converting == job_id
    if converting and _pulldown is not None:
        _pulldown.ffmpeg_cancel()


def _emit(job_id, **event):
    if _pulldown is not None:
        _pulldown.event(job_id, json.dumps(event))


def _check(job_id):
    with _lock:
        if job_id in _canceled:
            raise Canceled()


class _Log:
    """yt-dlp logs here instead of stdout; errors are kept for the person to read."""

    def __init__(self):
        self.errors = []

    def debug(self, msg):
        pass

    def info(self, msg):
        pass

    def warning(self, msg):
        pass

    def error(self, msg):
        self.errors.append(msg)


# Describing formats ---------------------------------------------------------------------------


def _has(value):
    return value not in (None, "none")


def _kind(f):
    v, a = f.get("vcodec"), f.get("acodec")
    if v == "none" and _has(a):
        return "audio"
    if a == "none" and _has(v):
        return "video"
    if v == "none" and a == "none":
        return "other"  # storyboards and the like
    return "both"  # includes formats whose codecs the site didn't say


def video_codec(f):
    v = str(f.get("vcodec") or "").lower()
    for prefix, name in (("avc", "h264"), ("h264", "h264"), ("hvc", "hevc"), ("hev", "hevc"),
                         ("h265", "hevc"), ("vp09", "vp9"), ("vp9", "vp9"), ("vp8", "vp8"),
                         ("av01", "av1"), ("av1", "av1")):
        if v.startswith(prefix):
            return name
    if not _has(f.get("vcodec")):  # Unsaid: go by the file type.
        return {"mp4": "h264", "m4v": "h264", "mov": "h264", "webm": "vp9"}.get(f.get("ext"), "")
    return v


def audio_codec(f):
    a = str(f.get("acodec") or "").lower()
    for prefix, name in (("mp4a.40.34", "mp3"), ("mp4a.6b", "mp3"), ("mp4a", "aac"), ("aac", "aac"),
                         ("opus", "opus"), ("vorbis", "vorbis"), ("mp3", "mp3"), ("flac", "flac")):
        if a.startswith(prefix):
            return name
    if not _has(f.get("acodec")):
        return {"mp4": "aac", "m4a": "aac", "mov": "aac", "webm": "opus", "mp3": "mp3",
                "ogg": "vorbis", "opus": "opus"}.get(f.get("ext"), "")
    return a


def _height(f):
    return f.get("height") or 0


def _lang_rank(f, language):
    """The chosen language first; then yt-dlp's own ranking, which puts the original language
    highest (10), dubbed tracks lower and audio description lowest. Sites with one track don't say."""
    code = (f.get("language") or "").lower()
    asked = 1 if language and (code == language or code.startswith(language + "-")) else 0
    pref = f.get("language_preference")
    pref = pref if isinstance(pref, (int, float)) and pref > -1000 else 0
    return (asked, pref)


def _usable(f):
    proto = f.get("protocol") or "https"
    return proto.startswith("http") or proto.startswith("m3u8") or proto == "http_dash_segments"


def _direct(f):
    return 1 if (f.get("protocol") or "https").startswith("http") else 0


# Choosing formats -----------------------------------------------------------------------------


def _video_rank(f, cap, wants, language):
    fits = _height(f) <= cap
    return (
        1 if wants is None or video_codec(f) in wants else 0,  # no re-encoding needed
        1 if fits else 0,
        _height(f) if fits else -_height(f),  # too big: the smallest of those
        _lang_rank(f, language) if _kind(f) == "both" else (0, 0),
        _direct(f),
        f.get("tbr") or 0,
    )


def _audio_rank(f, wants, language):
    return (
        _lang_rank(f, language),
        1 if wants is None or audio_codec(f) in wants else 0,
        _direct(f),
        f.get("abr") or f.get("tbr") or 0,
    )


def choose(formats, kind, height, target, language=""):
    """Returns the format ids to download: [one] or [video, audio]."""
    formats = [f for f in formats or [] if f.get("format_id") and _kind(f) != "other" and _usable(f)]
    if not formats:
        return ["best"]
    audio = [f for f in formats if _kind(f) == "audio"]
    both = [f for f in formats if _kind(f) == "both"]

    if kind == "audio":
        if audio:
            return [max(audio, key=lambda f: _audio_rank(f, AUDIO_WANTS[target], language))["format_id"]]
        if both:  # The sound will be taken out of the smallest video.
            return [min(both, key=lambda f: (tuple(-x for x in _lang_rank(f, language)), _height(f)))["format_id"]]
        return ["best"]

    cap = height or 10**6
    wants = VIDEO_WANTS[target]
    video = [f for f in formats if _kind(f) == "video"]
    best_both = max(both, key=lambda f: _video_rank(f, cap, wants, language)) if both else None
    best_video = max(video, key=lambda f: _video_rank(f, cap, wants, language)) if video and audio else None
    # A separate picture is only worth joining when it's better than the best file with sound.
    if best_video and (not best_both or _video_rank(best_video, cap, wants, language)[:3]
                       > _video_rank(best_both, cap, wants, language)[:3]):
        best_audio = max(audio, key=lambda f: _audio_rank(f, AUDIO_WANTS[target], language))
        return [best_video["format_id"], best_audio["format_id"]]
    if best_both:
        return [best_both["format_id"]]
    return ["best"]


# Converting -----------------------------------------------------------------------------------


def _video_bitrate(height):
    return "%dk" % (8000 if height > 1080 else 5000 if height > 720 else 2500 if height > 480 else 1200)


def plan(files, picked, kind, target, title, out_base):
    """The ffmpeg arguments that turn the downloaded files into the chosen type.
    Returns (arguments or None when nothing needs doing, final path)."""
    first = files[0]
    if kind == "audio":
        fmt = picked[0]
        codec = audio_codec(fmt) if _kind(fmt) == "audio" else ""
        if target == "original":
            if _kind(fmt) == "audio":
                return None, first
            ext = {"aac": "m4a", "opus": "opus", "vorbis": "ogg", "mp3": "mp3", "flac": "flac"}.get(codec, "m4a")
            return _audio_args(first, codec, ext, title, out_base)
        return _audio_args(first, codec, target, title, out_base)

    # Video.
    vfmt = picked[0]
    afmt = picked[1] if len(picked) > 1 else picked[0]
    vcodec, acodec = video_codec(vfmt), audio_codec(afmt)
    has_audio = len(files) > 1 or _has(vfmt.get("acodec")) or vfmt.get("acodec") is None
    ext = target
    if target == "original":
        if len(files) == 1:
            return None, first
        ext = "webm" if vcodec in VIDEO_FITS["webm"] and acodec in AUDIO_FITS["webm"] else \
              "mp4" if vcodec in VIDEO_FITS["mp4"] and acodec in AUDIO_FITS["mp4"] else "mkv"
    copy_video = VIDEO_FITS[ext] is None or vcodec in VIDEO_FITS[ext]
    copy_audio = AUDIO_FITS[ext] is None or acodec in AUDIO_FITS[ext]
    if len(files) == 1 and copy_video and copy_audio and first.lower().endswith("." + ext):
        return None, first

    out = "%s.%s" % (out_base, ext)
    args = ["-y", "-hide_banner", "-i", files[0]]
    if len(files) > 1:
        args += ["-i", files[1], "-map", "0:v:0", "-map", "1:a:0"]
    else:
        args += ["-map", "0:v:0"] + (["-map", "0:a:0?"] if has_audio else [])
    if copy_video:
        args += ["-c:v", "copy"]
        if ext in ("mp4", "mov") and vcodec == "hevc":
            args += ["-tag:v", "hvc1"]  # Apple players need this tag for HEVC.
    elif ext == "webm":
        args += ["-c:v", "libvpx-vp9", "-deadline", "realtime", "-cpu-used", "8", "-row-mt", "1",
                 "-b:v", _video_bitrate(_height(vfmt))]
    else:  # The phone's hardware encoder: fast and cool.
        args += ["-c:v", "h264_videotoolbox", "-b:v", _video_bitrate(_height(vfmt)), "-pix_fmt", "yuv420p"]
    if copy_audio:
        args += ["-c:a", "copy"]
    elif ext == "webm":
        args += ["-c:a", "libopus", "-b:a", "160k"]
    elif ext == "avi":
        args += ["-c:a", "libmp3lame", "-q:a", "2"]
    else:
        args += ["-c:a", "aac", "-b:a", "192k"]
    if ext in ("mp4", "mov"):
        args += ["-movflags", "+faststart"]
    args += ["-metadata", "title=" + title, out]
    return args, out


def _audio_args(source, codec, ext, title, out_base):
    out = "%s.%s" % (out_base, ext)
    copy = codec in (AUDIO_FITS.get(ext) or ())
    encoders = {
        "mp3": ["-c:a", "libmp3lame", "-q:a", "0"],  # VBR, about 245 kbit/s, as on Android
        "m4a": ["-c:a", "aac", "-b:a", "192k"],
        "opus": ["-c:a", "libopus", "-b:a", "160k"],
        "ogg": ["-c:a", "libvorbis", "-q:a", "6"],
        "wav": ["-c:a", "pcm_s16le"],
        "flac": ["-c:a", "flac"],
    }
    args = ["-y", "-hide_banner", "-i", source, "-vn", "-map", "0:a:0"]
    args += ["-c:a", "copy"] if copy else encoders[ext]
    args += ["-metadata", "title=" + title, out]
    return args, out


def _convert(job_id, args, duration, target):
    global _converting
    _check(job_id)
    _emit(job_id, type="processing")
    with _lock:
        _converting = job_id
    try:
        code, log = _pulldown.ffmpeg(job_id, args, float(duration or 0))
    finally:
        with _lock:
            _converting = None
    _check(job_id)
    if code != 0:
        lines = [l.strip() for l in (log or "").splitlines() if l.strip()]
        raise RuntimeError("Couldn't save as %s: %s" % (target.upper(), lines[-1] if lines else "ffmpeg failed"))


# Downloading ----------------------------------------------------------------------------------


def _options(args, log):
    opts = {
        "logger": log,
        "quiet": True,
        "no_warnings": True,
        "noprogress": True,
        "noplaylist": True,
        "updatetime": False,
        "windowsfilenames": True,
        "retries": 10,
        "fragment_retries": 10,
        "socket_timeout": 30,
        "concurrent_fragment_downloads": 4,
        "paths": {"home": args["dir"], "temp": args["dir"]},
        "outtmpl": "%(title).80B [%(id).40B].f%(format_id)s.%(ext)s",
        "format": "best/bestvideo/bestaudio",
    }
    if args.get("maxItems", 0) > 0:
        opts["playlist_items"] = "1:%d" % args["maxItems"]
    if args.get("cookies"):
        opts["cookiefile"] = args["cookies"]
    if args.get("userAgent"):
        opts["http_headers"] = {"User-Agent": args["userAgent"]}
    return opts


def download(raw):
    args = json.loads(raw)
    job_id = args["id"]
    kind = args["kind"]
    target = args.get("format") or ("mp3" if kind == "audio" else "mp4")
    if target not in (AUDIO_TYPES if kind == "audio" else VIDEO_TYPES):
        target = "original"
    language = (args.get("language") or "").lower()
    with _lock:
        _canceled.discard(job_id)

    from yt_dlp import YoutubeDL

    log = _Log()
    base = _options(args, log)
    try:
        with YoutubeDL(base) as ydl:
            info = ydl.extract_info(args["url"], download=False)
        if info is None:
            raise RuntimeError(log.errors[-1] if log.errors else "No video was found at this link.")
        entries = [e for e in (info.get("entries") or []) if e] if info.get("_type") == "playlist" else [info]
        if not entries:
            raise RuntimeError("No video in this post.")
        if any(e.get("is_live") for e in entries):
            raise RuntimeError("This is a live stream that's still going, so it can't be downloaded yet.")

        items = []
        count = len(entries)
        for index, entry in enumerate(entries, 1):
            _check(job_id)
            title = entry.get("title") or info.get("title") or "Video"
            _emit(
                job_id,
                type="meta",
                title=title,
                thumbnail=entry.get("thumbnail") or info.get("thumbnail") or "",
                site=entry.get("extractor_key") or info.get("extractor_key") or "",
                item=index,
                items=count,
            )
            formats = entry.get("formats") or [entry]
            format_ids = choose(formats, kind, args.get("height", 0), target, language)
            by_id = {f.get("format_id"): f for f in formats}
            picked = [by_id.get(i, entry) for i in format_ids]
            files = [_fetch(job_id, base, log, entry, fid, index, count, track, len(format_ids))
                     for track, fid in enumerate(format_ids)]
            out_base = re.sub(r"\.f[^. ]+$", "", os.path.splitext(files[0])[0])
            ffmpeg_args, final = plan(files, picked, kind, target, title, out_base)
            if ffmpeg_args:
                _convert(job_id, ffmpeg_args, entry.get("duration"), target)
                for f in files:
                    if f != final and os.path.exists(f):
                        os.remove(f)
            items.append({"title": title, "files": [final]})
        return json.dumps({"items": items})
    except Canceled:
        return json.dumps({"canceled": True})
    except Exception as e:
        with _lock:
            if job_id in _canceled:
                return json.dumps({"canceled": True})
        message = str(e) if isinstance(e, RuntimeError) else (log.errors[-1] if log.errors else str(e))
        return json.dumps({"error": message})


def _fetch(job_id, base, log, entry, format_id, item, items, track, tracks):
    done = []

    def hook(d):
        _check(job_id)
        if d.get("status") == "downloading":
            total = d.get("total_bytes") or d.get("total_bytes_estimate") or 0
            part = min(1.0, (d.get("downloaded_bytes") or 0) / total) if total else 0.0
            # The picture is nearly all of the bytes, so it gets nearly all of the bar.
            if tracks > 1:
                part = part * 0.9 if track == 0 else 0.9 + part * 0.1
            _emit(
                job_id,
                type="progress",
                fraction=(item - 1 + part) / items,
                speed=int(d.get("speed") or 0),
                eta=int(d.get("eta") or -1),
            )
        elif d.get("status") == "finished":
            done.append(d.get("filename") or (d.get("info_dict") or {}).get("filepath"))

    from yt_dlp import YoutubeDL

    with YoutubeDL(dict(base, format=format_id, progress_hooks=[hook])) as ydl:
        result = ydl.process_ie_result(dict(entry), download=True)
    _check(job_id)
    path = None
    for d in (result or {}).get("requested_downloads") or []:
        path = d.get("filepath") or path
    path = path or (done[-1] if done else None)
    if not path or not os.path.exists(path):
        raise RuntimeError(log.errors[-1] if log.errors else "The download failed.")
    return path
