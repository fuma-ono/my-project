"""冒頭のタイトル(日付のテロップ。ROADMAP 2-6)

使うのは撮影日だけ。場所(位置情報)・人の名前・ファイル名など、ほかの個人の情報は使わない。
撮影日は動画のメタデータから読む。iPhone の com.apple.quicktime.creationdate(時差つき)を優先し、
無ければ creation_time(UTC)を DEFAULT_TZ(既定 Asia/Tokyo、環境変数 VAE_CAPTURE_TZ)の日付に直す。ファイルの更新日時は撮影日ではない(コピー・ダウンロードで変わる)ので使わず、
撮影日がわからなければタイトルを出さない。
見た目は編集スタイルごと: Vlog = 左下に日付と曜日、シネマ = 下寄りの中央に字間を空けた日付をゆっくり出す、SNS = 出さない(最初の 1 秒で掴むため)。
"""
import datetime
import json
import os
import re

from .. import proc

WEEKDAY = ["MON", "TUE", "WED", "THU", "FRI", "SAT", "SUN"]
LOOKS = {
    # 位置(ASS の Alignment: 1 = 左下、2 = 下の中央)、大きさ(短辺に対する割合)、表示(秒)、フェード(ミリ秒)
    "vlog": dict(align=1, size=0.075, sub_size=0.5, start=0.3, dur=3.0, fade=(300, 400), bold=1, spacing=0.0,
                 margin_l=0.06, margin_v=0.20, fmt="vlog"),
    # シネマ: 中央の横の線(地平線・木の並び)に重なると細い文字が読めなかった(2026-12-18 の目視)ため、下寄りの中央・縁取りを太く。
    # 字幕(下から 8%・2 行)より上に置く
    "cinema": dict(align=2, size=0.055, sub_size=0.0, start=0.5, dur=3.5, fade=(800, 800), bold=0, spacing=0.35,
                   margin_l=0.0, margin_v=0.30, fmt="cinema", outline=0.08),
}
FONT = "Noto Sans CJK JP"


# 時差の無い撮影時刻(creation_time は UTC)を日付にするときの時間帯。日本向けのアプリなので東京を既定にし、環境変数で変えられる。
# サーバーの時間帯(多くは UTC)で日付にすると、日本の 0〜9 時に撮った動画が前の日になる(Q-31)
DEFAULT_TZ = os.environ.get("VAE_CAPTURE_TZ", "Asia/Tokyo")


def _zone(name):
    try:
        from zoneinfo import ZoneInfo
        return ZoneInfo(name)
    except Exception:                                            # 時間帯のデータが無い環境。東京は夏時間が無いので +9 時間で同じ
        if name == "Asia/Tokyo":
            return datetime.timezone(datetime.timedelta(hours=9))
        raise


def _parse(v):
    """メタデータの時刻(「2026-11-01T05:29:29.000000Z」「2026-11-01T14:29:29+0900」)→ datetime(時差つき)。読めなければ None"""
    v = v.strip()
    m = re.match(r"(\d{4}-\d{2}-\d{2})[T ](\d{2}:\d{2}:\d{2})(?:\.\d+)?\s*(Z|[+-]\d{2}:?\d{2})?$", v)
    if not m:
        return None
    off = m.group(3)
    try:
        dt = datetime.datetime.fromisoformat(f"{m.group(1)}T{m.group(2)}")
    except ValueError:
        return None
    if off and off != "Z":
        sign = 1 if off[0] == "+" else -1
        hh, mm = int(off[1:3]), int(off[-2:])
        return dt.replace(tzinfo=datetime.timezone(sign * datetime.timedelta(hours=hh, minutes=mm)))
    return dt.replace(tzinfo=datetime.timezone.utc) if off == "Z" else dt   # 時差の書いてない時刻は naive のまま返す


def capture_date(path, tz=None):
    """撮影日(datetime.date)。わからなければ None。
    1. com.apple.quicktime.creationdate(iPhone。撮った場所の時刻と時差) → その時刻の日付をそのまま使う
    2. creation_time: 時差が書いてあれば(UTC 以外)その時刻の日付。UTC(Z)か時差の無い時刻なら、tz(既定 DEFAULT_TZ)の日付にする"""
    try:
        j = json.loads(proc.run_text(["ffprobe", "-v", "error", "-show_entries", "format_tags:stream_tags", "-of", "json", path]))
    except Exception:
        return None
    zone = _zone(tz or DEFAULT_TZ)
    tags = [j.get("format", {}).get("tags", {})] + [s.get("tags", {}) for s in j.get("streams", [])]
    for t in tags:                                               # 撮影した場所の時刻(時差つき)。日付の部分をそのまま使う
        v = t.get("com.apple.quicktime.creationdate")
        if v and len(v) >= 10:
            dt = _parse(v)
            if dt is not None and dt.year >= 2000:
                return dt.date()
            try:
                d = datetime.date.fromisoformat(v[:10])
                if d.year >= 2000:
                    return d
            except ValueError:
                pass
    for t in tags:
        v = t.get("creation_time")
        dt = _parse(v) if v else None
        if dt is None or dt.year < 2000:                         # 時計が初期値のままの機器(1970 年・1904 年)
            continue
        if dt.tzinfo is None:
            dt = dt.replace(tzinfo=datetime.timezone.utc)        # MP4 の creation_time は UTC と決まっている
        if dt.utcoffset() == datetime.timedelta(0):
            dt = dt.astimezone(zone)
        return dt.date()
    return None


def text_for(dates, fmt):
    """日付の並び → (主の文字列, 添えの文字列)"""
    a, b = min(dates), max(dates)
    if fmt == "cinema":
        main = f"{a.year} . {a.month:02d} . {a.day:02d}"
        if b != a:
            main += f"  —  {b.month:02d} . {b.day:02d}" if b.year == a.year else f"  —  {b.year} . {b.month:02d} . {b.day:02d}"
        return main, ""
    main = f"{a.year}.{a.month:02d}.{a.day:02d}"
    if b == a:
        return main, WEEKDAY[a.weekday()]
    return main + (f" – {b.month:02d}.{b.day:02d}" if b.year == a.year else f" – {b.year}.{b.month:02d}.{b.day:02d}"), ""


def plan_title(clips, segments, style):
    """採用した区間の動画の撮影日からタイトルを決める。出さないときは None"""
    look = LOOKS.get(style or "vlog")
    if not look:
        return None
    by = {c["idx"]: c for c in clips}
    dates = []
    for idx in dict.fromkeys(s["clip"] for s in segments):
        c = by[idx]
        d = c.get("capture_date") if "capture_date" in c else capture_date(c["path"])
        if d:
            dates.append(d)
    if not dates:
        return None
    main, sub = text_for(dates, look["fmt"])
    return {"style": style or "vlog", "main": main, "sub": sub}


def to_ass(title, w, h, total):
    """タイトルだけの ASS(字幕とは別のファイル。字幕の見た目に影響しない)"""
    look = LOOKS[title["style"]]
    short = min(w, h)
    fs = max(24, int(short * look["size"]))
    ol = max(1, round(fs * look.get("outline", 0.05)))
    s0 = min(look["start"], total * 0.1)
    s1 = min(s0 + look["dur"], total * 0.6)
    ts = lambda x: f"{int(x // 3600)}:{int(x % 3600 // 60):02d}:{x % 60:05.2f}"
    sp = round(fs * look["spacing"], 1)
    text = title["main"]
    if title["sub"]:
        text += r"{\fs%d}  %s" % (max(12, int(fs * look["sub_size"])), title["sub"])
    head = ["[Script Info]", "ScriptType: v4.00+", f"PlayResX: {w}", f"PlayResY: {h}", "WrapStyle: 2", "",
            "[V4+ Styles]",
            "Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding",
            f"Style: Title,{FONT},{fs},&H00FFFFFF,&H000000FF,&H00202020,&H80000000,{look['bold']},0,0,0,100,100,{sp},0,1,{ol},"
            f"{max(1, ol)},{look['align']},{int(w * look['margin_l'])},{int(w * look['margin_l'])},{int(h * look['margin_v'])},1",
            "", "[Events]", "Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text"]
    body = [r"Dialogue: 1,%s,%s,Title,,0,0,0,,{\fad(%d,%d)}%s" % (ts(s0), ts(s1), look["fade"][0], look["fade"][1], text)]
    return "\n".join(head + body) + "\n", (round(s0, 2), round(s1, 2))


def write(title, w, h, total, work):
    """ASS を作業フォルダに書き、ファイル名と表示時間を返す"""
    txt, span = to_ass(title, w, h, total)
    p = os.path.join(work, "title.ass")
    with open(p, "w", encoding="utf-8") as f:
        f.write(txt)
    return os.path.basename(p), span
