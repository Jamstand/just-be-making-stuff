"""Send Later for Outlook (Windows).

Scans every Outlook account for emails waiting to be sent (drafts, emails
tagged "Send Later" or flagged, and the Outbox), shows them as Apple TV style
cards, and schedules them like iMessage "Send Later". While anything is
scheduled the PC stays awake and unlocked. Times follow the Windows clock.
"""

import ctypes
import datetime as dt
import json
import os
import re
import subprocess
import threading
import time
import tkinter as tk
from tkinter import messagebox, ttk

import pythoncom
import win32com.client

import updater

APP_DIR = os.path.join(os.environ.get("APPDATA", os.path.expanduser("~")), "SendLater")
HISTORY_FILE = os.path.join(APP_DIR, "history.json")
LOG_FILE = os.path.join(APP_DIR, "log.txt")
os.makedirs(APP_DIR, exist_ok=True)

OL_DRAFTS, OL_OUTBOX = 16, 4
NEVER = "1/1/4501"  # Outlook's "no deferred delivery"
TAG = "Send Later"
ES_CONTINUOUS, ES_SYSTEM, ES_DISPLAY = 0x80000000, 0x1, 0x2

# ------------------------------------------------------------- system helpers


def log(text):
    line = f"[{dt.datetime.now():%Y-%m-%d %H:%M:%S}] {text}"
    with open(LOG_FILE, "a", encoding="utf-8") as f:
        f.write(line + "\n")
    return line


def keep_awake(on):
    ctypes.windll.kernel32.SetThreadExecutionState(
        ES_CONTINUOUS | ((ES_SYSTEM | ES_DISPLAY) if on else 0))


def nudge():
    """Tap F15 (unused key) so Windows' idle lock timer resets."""
    user32 = ctypes.windll.user32
    user32.keybd_event(0x7E, 0, 0, 0)
    user32.keybd_event(0x7E, 0, 2, 0)


def outlook():
    return win32com.client.Dispatch("Outlook.Application").GetNamespace("MAPI")


def com_time(value):
    """Outlook date -> naive local datetime, or None for 'never'."""
    try:
        if value.year >= 4500:
            return None
        return dt.datetime(value.year, value.month, value.day, value.hour, value.minute)
    except Exception:
        return None


def nice_time(t):
    today = dt.date.today()
    if t.date() == today:
        day = "Today"
    elif t.date() == today + dt.timedelta(days=1):
        day = "Tomorrow"
    else:
        day = t.strftime("%a, %b %d").replace(" 0", " ")
    return f"{day} at {t.strftime('%I:%M %p').lstrip('0')}"


def countdown(t):
    s = int((t - dt.datetime.now()).total_seconds())
    if s <= 0:
        return "Sending Now"
    d, s = divmod(s, 86400)
    h, s = divmod(s, 3600)
    m, s = divmod(s, 60)
    if d:
        return f"in {d}d {h}h"
    if h:
        return f"in {h}h {m:02d}m"
    return f"in {m}m {s:02d}s"


def scan():
    """Every email waiting to be sent, across all Outlook accounts."""
    ns = outlook()
    found = []
    for store in ns.Stores:
        for kind, fid in (("draft", OL_DRAFTS), ("outbox", OL_OUTBOX)):
            try:
                folder = store.GetDefaultFolder(fid)
            except Exception:
                continue  # e.g. an archive with no Drafts folder
            for it in folder.Items:
                try:
                    if it.Class != 43:  # mail items only
                        continue
                    body = re.sub(r"\s+", " ", it.Body or "").strip()
                    found.append({
                        "id": it.EntryID, "store": store.StoreID, "account": store.DisplayName,
                        "kind": kind, "to": it.To or "", "subject": it.Subject or "No Subject",
                        "body": body[:220],
                        "when": com_time(it.DeferredDeliveryTime) if kind == "outbox" else None,
                        "tagged": TAG in (it.Categories or "") or it.FlagStatus == 2,
                    })
                except Exception as e:
                    log(f"Skipped an item in {store.DisplayName}: {e}")

    # emails open in a compose window: new ones aren't in Drafts until saved
    try:
        app = win32com.client.Dispatch("Outlook.Application")
        by_id = {f["id"]: f for f in found}
        for i in range(1, app.Inspectors.Count + 1):
            try:
                it = app.Inspectors.Item(i).CurrentItem
                if it.Class != 43 or it.Sent:
                    continue
                eid = it.EntryID or ""
                if eid in by_id:  # a saved draft that's also open
                    by_id[eid]["inspector"] = i
                    continue
                body = re.sub(r"\s+", " ", it.Body or "").strip()
                found.append({
                    "id": f"open:{i}", "inspector": i, "store": "", "account": "Open in Outlook",
                    "kind": "draft", "to": it.To or "", "subject": it.Subject or "No Subject",
                    "body": body[:220], "when": None, "tagged": False,
                })
            except Exception as e:
                log(f"Skipped an open window: {e}")
    except Exception as e:
        log(f"Couldn't check open windows: {e}")
    return found


def shelves_for(items):
    scheduled = sorted((i for i in items if i["kind"] == "outbox" and i["when"]), key=lambda i: i["when"])
    tagged = [i for i in items if i["kind"] == "draft" and i["tagged"]]
    stuck = [i for i in items if i["kind"] == "outbox" and not i["when"]]
    opened = [i for i in items if i["kind"] == "draft" and i.get("inspector")]
    tagged = [i for i in tagged if not i.get("inspector")]
    drafts = [i for i in items if i["kind"] == "draft" and not i["tagged"] and not i.get("inspector")]
    return [(name, rows) for name, rows in (
        ("Scheduled", scheduled), ("Open in Outlook", opened), ("Tagged for Later", tagged),
        ("Outbox", stuck), ("Drafts", drafts)) if rows]


# ------------------------------------------------------------- look

THEMES = {
    "dark": dict(BG="#000000", CARD="#1C1C1E", CARD_FOCUS="#2C2C2E", LINE="#2C2C2E", TEXT="#F5F5F7",
                 TEXT_2="#AEAEB2", MUTED="#7C7C80", ACCENT="#0A84FF", ACCENT_HOVER="#409CFF",
                 ACCENT_TEXT="#64A8FF", SURFACE="#1C1C1E", SELECT="#2C2C2E", HERO="#1C1C1E",
                 HALO="#161618", EDGE="#D1D1D6", WARN="#FFB340", KEY="#2C2C2E", BAR="#161618"),
    "light": dict(BG="#F1F1F3", CARD="#FFFFFF", CARD_FOCUS="#FFFFFF", LINE="#E1E1E6", TEXT="#18181C",
                  TEXT_2="#54545E", MUTED="#83838E", ACCENT="#2F5BD3", ACCENT_HOVER="#2850BD",
                  ACCENT_TEXT="#2F5BD3", SURFACE="#FFFFFF", SELECT="#EDF0F7", HERO="#FFFFFF", BAR="#F7F7F9",
                  HALO="#DADAE0", EDGE="#B4B4BF", WARN="#A8620A", KEY="#E6E6EA"),
}
globals().update(THEMES["dark"])
# SF Pro is licensed for Apple platforms only; on Windows the stack falls back to Segoe UI Variable
FONT_STACK = ["SF Pro Text", "Segoe UI Variable Text", "Segoe UI"]
STRONG_STACK = ["SF Pro Text Semibold", "Segoe UI Variable Text Semibold", "Segoe UI Semibold"]
DISPLAY_STACK = ["SF Pro Display", "Segoe UI Variable Display", "Segoe UI"]
FONT = "Segoe UI"
STRONG = "Segoe UI Semibold"  # 600 weight; falls back to bold when missing
DISPLAY = "Segoe UI"


def strong(size):
    return (STRONG, size) if STRONG else (FONT, size, "bold")


def display(size):
    """Bold display face for big titles and the countdown."""
    return (DISPLAY, size, "bold")


def pick_fonts(root):
    global FONT, STRONG, DISPLAY
    import tkinter.font as tkfont
    have = set(tkfont.families(root))
    FONT = next((f for f in FONT_STACK if f in have), "TkDefaultFont")
    STRONG = next((f for f in STRONG_STACK if f in have), None)
    DISPLAY = next((f for f in DISPLAY_STACK if f in have), FONT)


SETTINGS_FILE = os.path.join(APP_DIR, "settings.json")


def system_theme():
    """Follow Windows' app theme (Settings > Personalization > Colors)."""
    try:
        import winreg
        key = winreg.OpenKey(winreg.HKEY_CURRENT_USER,
                             r"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize")
        return "light" if winreg.QueryValueEx(key, "AppsUseLightTheme")[0] else "dark"
    except Exception:
        return "dark"


def load_settings():
    try:
        return json.load(open(SETTINGS_FILE, encoding="utf-8"))
    except (OSError, ValueError):
        return {}


def save_settings(data):
    json.dump(data, open(SETTINGS_FILE, "w", encoding="utf-8"), indent=2)


AVATAR = ["#5767C4", "#3C8573", "#A8643F", "#7F58A8", "#3B76A3", "#9E4E5B"]  # muted, readable with white

CARD_W, CARD_H, GAP = 300, 176, 28
FOCUS_SCALE = 1.06
FOCUS_MS = 260  # spring-like ease-out, close to cubic-bezier(0.25, 1, 0.5, 1)


def rounded(c, x1, y1, x2, y2, r, **kw):
    pts = [x1 + r, y1, x2 - r, y1, x2, y1, x2, y1 + r, x2, y2 - r, x2, y2,
           x2 - r, y2, x1 + r, y2, x1, y2, x1, y2 - r, x1, y1 + r, x1, y1]
    return c.create_polygon(pts, smooth=True, **kw)


def mix(a, b, t):
    a, b = [int(a[i:i + 2], 16) for i in (1, 3, 5)], [int(b[i:i + 2], 16) for i in (1, 3, 5)]
    return "#" + "".join(f"{round(x + (y - x) * t):02x}" for x, y in zip(a, b))


def initials(to):
    name = (to.split(";")[0].split(",")[0] or "?").strip()
    name = name.split("@")[0].replace(".", " ").replace("_", " ")
    parts = [p for p in name.split() if p[:1].isalnum()]
    return ("".join(p[0] for p in parts[:2]) or "?").upper()


def clip(text, n):
    """Fit text to n characters by cutting at a word break; no trailing ellipsis."""
    if len(text) <= n:
        return text
    cut = text[:n].rsplit(" ", 1)[0] if " " in text[:n] else text[:n]
    return cut.rstrip(" ,;:-–—")


def preview(text, n):
    """Body preview: end on a whole sentence or clause, never mid-phrase."""
    if len(text) <= n:
        return text
    head = text[:n]
    for mark in (". ", "! ", "? ", ", ", "; ", " - "):
        i = head.rfind(mark)
        if i >= n * 0.4:
            return head[:i + 1].rstrip(",;- ")
    return clip(text, n)


def apply_style(root):
    root.configure(bg=BG)
    s = ttk.Style(root)
    s.theme_use("clam")
    for w in ("TCombobox", "TSpinbox"):
        s.configure(w, fieldbackground=CARD, background=CARD, foreground=TEXT, arrowcolor=TEXT_2,
                    bordercolor=LINE, lightcolor=CARD, darkcolor=CARD, padding=6, insertcolor=TEXT)
        s.map(w, bordercolor=[("focus", ACCENT)], fieldbackground=[("readonly", CARD)],
              selectbackground=[("readonly", CARD)], selectforeground=[("readonly", TEXT)])
    root.option_add("*TCombobox*Listbox.font", (FONT, 10))
    root.option_add("*TCombobox*Listbox.background", CARD)
    root.option_add("*TCombobox*Listbox.foreground", TEXT)
    root.option_add("*TCombobox*Listbox.selectBackground", ACCENT)


class Button(tk.Canvas):
    """Pill button, 44px tall: 'primary' (accent fill) or 'link' (quiet tinted pill)."""

    def __init__(self, parent, text, command, kind="primary"):
        bg = parent["bg"]
        primary = kind == "primary"
        font = strong(11) if primary else (FONT, 11)
        import tkinter.font as tkfont
        w = tkfont.Font(font=font).measure(text) + 48
        super().__init__(parent, width=w, height=44, bg=bg, highlightthickness=0, cursor="hand2",
                         takefocus=1)
        self.fills = (ACCENT, ACCENT_HOVER) if primary else (SELECT, mix(SELECT, TEXT_2, 0.15))
        self.ink = "#FFFFFF" if primary else TEXT
        self.text, self.font, self.w, self.command = text, font, w, command
        self.paint(0)
        self.bind("<Enter>", lambda e: self.paint(1))
        self.bind("<Leave>", lambda e: self.paint(0))
        self.bind("<FocusIn>", lambda e: self.paint(1, ring=True))
        self.bind("<FocusOut>", lambda e: self.paint(0))
        self.bind("<ButtonPress-1>", lambda e: self.paint(1, press=True))
        self.bind("<ButtonRelease-1>", lambda e: (self.paint(1), self.command()))
        self.bind("<Return>", lambda e: self.command())

    def paint(self, hover, press=False, ring=False):
        self.delete("all")
        inset = 2 if press else 0  # tiny press-in instead of a colour flash
        if ring:
            rounded(self, 1, 1, self.w - 1, 43, 21, fill="", outline=ACCENT, width=2)
        rounded(self, 3 + inset, 3 + inset, self.w - 3 - inset, 41 - inset, 19 - inset,
                fill=self.fills[hover], outline="")
        self.create_text(self.w / 2, 22, text=self.text, fill=self.ink, font=self.font)


class Sheet(tk.Toplevel):
    """Dark modal sheet centred over the main window."""

    def __init__(self, parent, title, subtitle=""):
        super().__init__(parent, bg=SURFACE)
        self.title(title)
        self.resizable(False, False)
        self.transient(parent)
        self.result = None
        self.body = tk.Frame(self, bg=SURFACE, padx=28, pady=24)
        self.body.pack(fill="both")
        tk.Label(self.body, text=title, bg=SURFACE, fg=TEXT, font=strong(18)).pack(anchor="w")
        if subtitle:
            tk.Label(self.body, text=subtitle, bg=SURFACE, fg=TEXT_2, font=(FONT, 10),
                     wraplength=380, justify="left").pack(anchor="w", pady=(2, 16))
        self.bind("<Escape>", lambda e: self.destroy())

    def option(self, label, right, value):
        row = tk.Frame(self.body, bg=SURFACE, cursor="hand2", takefocus=1)
        row.pack(fill="x")
        a = tk.Label(row, text=label, bg=SURFACE, fg=TEXT, font=(FONT, 11), anchor="w", pady=10, padx=10)
        a.pack(side="left")
        b = tk.Label(row, text=right, bg=SURFACE, fg=MUTED, font=(FONT, 10), pady=10, padx=10)
        b.pack(side="right")
        ws = (row, a, b)

        def on(e=None):
            for x in ws:
                x.config(bg=SELECT)

        def off(e=None):
            for x in ws:
                x.config(bg=SURFACE)
        for w in ws:
            w.bind("<Enter>", on)
            w.bind("<Leave>", off)
            w.bind("<Button-1>", lambda e: self.done(value))
        row.bind("<FocusIn>", on)
        row.bind("<FocusOut>", off)
        row.bind("<Return>", lambda e: self.done(value))
        return row

    def show(self, parent):
        self.update_idletasks()
        x = parent.winfo_rootx() + (parent.winfo_width() - self.winfo_width()) // 2
        y = parent.winfo_rooty() + 90
        self.geometry(f"+{max(x, 0)}+{max(y, 0)}")
        if hasattr(parent, "dimmed"):  # dim the content behind the sheet
            parent.dimmed = True
            parent.draw()
        self.grab_set()
        self.wait_window()
        if hasattr(parent, "dimmed"):
            parent.dimmed = False
            parent.draw()
        return self.result

    def done(self, value):
        self.result = value
        self.destroy()


class Wheel(tk.Canvas):
    """iOS-style scroll wheel: drag, mouse wheel, click or arrow keys; snaps to the centre row."""
    ROW, SHOW = 36, 5

    def __init__(self, parent, values, index, width, on_change):
        super().__init__(parent, width=width, height=self.ROW * self.SHOW, bg=SURFACE,
                         highlightthickness=0, takefocus=1, cursor="sb_v_double_arrow")
        self.values, self.index, self.pos, self.w = values, index, float(index), width
        self.on_change, self.drag_y, self.dragged, self.anim = on_change, None, False, None
        self.bind("<MouseWheel>", lambda e: self.step(-1 if e.delta > 0 else 1))
        self.bind("<Button-4>", lambda e: self.step(-1))
        self.bind("<Button-5>", lambda e: self.step(1))
        self.bind("<ButtonPress-1>", self.press)
        self.bind("<B1-Motion>", self.motion)
        self.bind("<ButtonRelease-1>", self.release)
        self.bind("<Up>", lambda e: (self.step(-1), "break")[1])
        self.bind("<Down>", lambda e: (self.step(1), "break")[1])
        self.bind("<Left>", lambda e: (self.tk_focusPrev().focus_set(), "break")[1])
        self.bind("<Right>", lambda e: (self.tk_focusNext().focus_set(), "break")[1])
        self.bind("<FocusIn>", lambda e: self.draw())
        self.bind("<FocusOut>", lambda e: self.draw())
        self.draw()

    def draw(self):
        self.delete("all")
        H, R = self.ROW * self.SHOW, self.ROW
        mid = H / 2
        focus = self.focus_get() is self
        rounded(self, 2, mid - R / 2, self.w - 2, mid + R / 2, 10, fill=SELECT,
                outline=ACCENT if focus else "", width=1)
        first = max(0, int(self.pos) - 3)
        for i in range(first, min(len(self.values), int(self.pos) + 4)):
            d = i - self.pos
            y = mid + d * R
            fade = min(abs(d) * 0.32, 0.8)
            self.create_text(self.w / 2, y, text=self.values[i], fill=mix(TEXT, SURFACE, fade),
                             font=strong(13) if abs(d) < 0.5 else (FONT, 12))

    def set_index(self, i):
        i = max(0, min(len(self.values) - 1, i))
        changed = i != self.index
        self.index = i
        if changed:
            self.on_change()
        self.glide()

    def step(self, n):
        self.set_index(self.index + n)

    def glide(self):
        if self.anim:
            self.after_cancel(self.anim)
        self.pos += (self.index - self.pos) * 0.35
        if abs(self.index - self.pos) < 0.01:
            self.pos = float(self.index)
            self.anim = None
        else:
            self.anim = self.after(16, self.glide)
        self.draw()

    def press(self, e):
        self.focus_set()
        self.drag_y, self.dragged = e.y, False

    def motion(self, e):
        dy = e.y - self.drag_y
        if abs(dy) > 3:
            self.dragged = True
        self.drag_y = e.y
        self.pos = max(0.0, min(len(self.values) - 1.0, self.pos - dy / self.ROW))
        self.draw()

    def release(self, e):
        if self.dragged:
            self.set_index(round(self.pos))
        else:  # click a row to jump to it
            self.set_index(self.index + round((e.y - self.ROW * self.SHOW / 2) / self.ROW))


class SendLaterDialog(Sheet):
    """iMessage-style picker: quick choices plus a custom date and time."""

    def __init__(self, parent, subject):
        super().__init__(parent, "Send Later", f"Choose when “{clip(subject, 32)}” sends")
        now = dt.datetime.now()
        tomorrow = now.date() + dt.timedelta(days=1)
        monday = now.date() + dt.timedelta(days=(7 - now.weekday()) or 7)
        first = None
        for label, t in (("In 1 Hour", now + dt.timedelta(hours=1)),
                         ("Tonight", dt.datetime.combine(now.date(), dt.time(21))),
                         ("Tomorrow Morning", dt.datetime.combine(tomorrow, dt.time(8))),
                         ("Monday Morning", dt.datetime.combine(monday, dt.time(8)))):
            if t > now:
                row = self.option(label, nice_time(t), t.replace(second=0, microsecond=0))
                first = first or row

        tk.Frame(self.body, bg=LINE, height=1).pack(fill="x", pady=(16, 8))

        # Custom Time: a row that drops down an iOS-style scroll wheel
        start = (now + dt.timedelta(hours=1)).replace(second=0, microsecond=0)
        self.days = [now.date() + dt.timedelta(days=i) for i in range(60)]
        row = tk.Frame(self.body, bg=SURFACE, cursor="hand2", takefocus=1)
        row.pack(fill="x")
        tk.Label(row, text="Custom Time", bg=SURFACE, fg=TEXT, font=(FONT, 11), pady=10, padx=10).pack(side="left")
        self.summary = tk.Label(row, text="", bg=SURFACE, fg=ACCENT_TEXT, font=(FONT, 10), pady=10, padx=10)
        self.summary.pack(side="right")
        for w in (row, *row.winfo_children()):
            w.bind("<Button-1>", lambda e: self.toggle_wheels())
        row.bind("<Return>", lambda e: self.toggle_wheels())
        row.bind("<FocusIn>", lambda e: [x.config(bg=SELECT) for x in (row, *row.winfo_children())])
        row.bind("<FocusOut>", lambda e: [x.config(bg=SURFACE) for x in (row, *row.winfo_children())])

        self.wheel_box = tk.Frame(self.body, bg=SURFACE)
        days = ["Today" if i == 0 else "Tomorrow" if i == 1 else d.strftime("%a, %b %d").replace(" 0", " ")
                for i, d in enumerate(self.days)]
        self.w_day = Wheel(self.wheel_box, days, (start.date() - now.date()).days, 150, self.changed)
        self.w_hour = Wheel(self.wheel_box, [str(h) for h in range(1, 13)], (start.hour % 12 or 12) - 1, 56,
                            self.changed)
        self.w_min = Wheel(self.wheel_box, [f"{m:02d}" for m in range(60)], start.minute, 56, self.changed)
        self.w_ampm = Wheel(self.wheel_box, ["AM", "PM"], 1 if start.hour >= 12 else 0, 56, self.changed)
        for w in (self.w_day, self.w_hour, self.w_min, self.w_ampm):
            w.pack(side="left", padx=2)
        self.wheels_open = False
        self.changed()

        actions = tk.Frame(self.body, bg=SURFACE)
        actions.pack(fill="x", pady=(24, 0))
        Button(actions, "Schedule", self.custom).pack(side="right")
        Button(actions, "Cancel", self.destroy, kind="link").pack(side="right", padx=(0, 12))
        self.bind("<Up>", lambda e: e.widget.tk_focusPrev().focus_set())
        self.bind("<Down>", lambda e: e.widget.tk_focusNext().focus_set())
        if first:
            self.after(50, first.focus_set)

    def toggle_wheels(self):
        if self.wheels_open:
            self.wheel_box.pack_forget()
        else:
            self.wheel_box.pack(after=self.summary.master, pady=(4, 0))
            self.w_day.focus_set()
        self.wheels_open = not self.wheels_open
        self.summary.config(text=self.summary_text())

    def value(self):
        h = (self.w_hour.index + 1) % 12 + (12 if self.w_ampm.index == 1 else 0)
        return dt.datetime.combine(self.days[self.w_day.index], dt.time(h, self.w_min.index))

    def summary_text(self):
        return nice_time(self.value()) + ("  ▴" if self.wheels_open else "  ▾")

    def changed(self):
        if hasattr(self, "summary"):
            self.summary.config(text=self.summary_text())

    def custom(self):
        t = self.value()
        if t <= dt.datetime.now():
            messagebox.showerror("Choose a Later Time", "That time has already passed", parent=self)
            return
        self.done(t)


# ------------------------------------------------------------- main window

class App(tk.Tk):
    def __init__(self):
        super().__init__()
        self.title(f"Send Later for Outlook  ·  v{updater.VERSION}")
        self.geometry("1280x860")
        self.minsize(960, 640)
        pick_fonts(self)
        self.settings = load_settings()
        self.theme = self.settings.get("theme") or system_theme()
        globals().update(THEMES[self.theme])
        apply_style(self)
        self.items, self.shelves = [], []
        self.row, self.col = 0, 0          # focused card
        self.offsets = {}                  # horizontal scroll per shelf
        self.focus_t = 1.0                 # focus animation 0 -> 1
        self.prev_focus = None
        self.awake = False
        self.after_done = "Do Nothing"
        self.message = ""
        self.watched = {}                  # entry id -> (subject, when) of scheduled items
        self.hits = []                     # (x1, y1, x2, y2, row, col) for mouse clicks
        self.scroll = 0                    # vertical scroll of hero + shelves
        self.dimmed = False                # True while a sheet is open

        self.c = tk.Canvas(self, bg=BG, highlightthickness=0)
        self.c.pack(fill="both", expand=True)
        self.c.bind("<Configure>", lambda e: self.draw())
        self.c.bind("<Button-1>", self.click)
        self.c.bind("<Double-Button-1>", lambda e: self.activate())
        self.c.bind("<MouseWheel>", lambda e: self.move(0, -1 if e.delta > 0 else 1))
        for key, fn in (("<Left>", lambda e: self.move(0, -1)), ("<Right>", lambda e: self.move(0, 1)),
                        ("<Up>", lambda e: self.move(-1, 0)), ("<Down>", lambda e: self.move(1, 0)),
                        ("<Return>", lambda e: self.activate()), ("<space>", lambda e: self.activate()),
                        ("r", lambda e: self.rescan()), ("<F5>", lambda e: self.rescan()),
                        ("a", lambda e: self.cycle_after()), ("t", lambda e: self.toggle_theme())):
            self.bind(key, fn)

        self.rescan()
        self.last_scan = time.time()
        self.bind("<FocusIn>", self.on_focus)
        self.tick()
        threading.Thread(target=self.watch, daemon=True).start()
        threading.Thread(target=self.auto_update, daemon=True).start()
        self.protocol("WM_DELETE_WINDOW", self.close)

    # ---- data
    def rescan(self):
        try:
            self.items = scan()
        except Exception as e:
            self.items = []
            self.message = "Can't reach Outlook. Open classic Outlook, then press R"
            log(f"Scan failed: {e}")
        self.shelves = shelves_for(self.items)
        for i in self.items:
            if i["kind"] == "outbox" and i["when"]:
                self.watched[i["id"]] = (i["subject"], i["when"])
        self.row = min(self.row, max(len(self.shelves) - 1, 0))
        self.col = min(self.col, max(len(self.shelves[self.row][1]) - 1, 0)) if self.shelves else 0
        self.draw()

    def on_focus(self, e):
        """Rescan when you switch back from Outlook, so new emails show up."""
        if e.widget is self and time.time() - self.last_scan > 3:
            self.last_scan = time.time()
            self.rescan()

    def focused(self):
        if not self.shelves:
            return None
        return self.shelves[self.row][1][self.col]

    def scheduled(self):
        return [i for i in self.items if i["kind"] == "outbox" and i["when"]]

    # ---- navigation
    def move(self, dr, dc):
        if not self.shelves:
            return
        r = max(0, min(len(self.shelves) - 1, self.row + dr))
        c = max(0, min(len(self.shelves[r][1]) - 1, self.col + dc))
        self.focus_on(r, c)

    def focus_on(self, r, c):
        if (r, c) == (self.row, self.col):
            return
        self.prev_focus = (self.row, self.col)
        self.row, self.col = r, c
        self.focus_t = 0.0
        self.focus_start = time.perf_counter()
        self.animate()

    def click(self, e):
        for x1, y1, x2, y2, r, c in self.hits:
            if x1 <= e.x <= x2 and y1 <= e.y <= y2:
                self.focus_on(r, c)
                return

    def animate(self):
        p = min(1.0, (time.perf_counter() - self.focus_start) * 1000 / FOCUS_MS)
        self.focus_t = 1 - (1 - p) ** 4  # ease-out quart: fast start, soft settle
        self.draw()
        if self.focus_t < 1.0:
            self.after(16, self.animate)

    def toggle_theme(self):
        self.theme = "light" if self.theme == "dark" else "dark"
        globals().update(THEMES[self.theme])
        self.settings["theme"] = self.theme
        save_settings(self.settings)
        apply_style(self)
        self.c.config(bg=BG)
        self.draw()

    def cycle_after(self):
        opts = ["Do Nothing", "Sleep", "Shut Down"]
        self.after_done = opts[(opts.index(self.after_done) + 1) % 3]
        self.draw()

    # ---- actions
    def activate(self):
        item = self.focused()
        if not item:
            return
        if item["kind"] == "outbox" and item["when"]:
            sheet = Sheet(self, clip(item["subject"], 32), f"Sends {nice_time(item['when'])}")
            first = sheet.option("Change Time", "", "change")
            sheet.option("Move to Drafts", "", "unschedule")
            sheet.option("Send Now", "", "now")
            sheet.bind("<Up>", lambda e: e.widget.tk_focusPrev().focus_set())
            sheet.bind("<Down>", lambda e: e.widget.tk_focusNext().focus_set())
            sheet.after(50, first.focus_set)
            choice = sheet.show(self)
            if choice == "change":
                self.schedule(item)
            elif choice == "unschedule":
                self.unschedule(item)
            elif choice == "now":
                self.send_at(item, None)
        else:
            self.schedule(item)

    def schedule(self, item):
        if not item["to"]:
            messagebox.showerror("Add a Recipient", "Add a recipient in Outlook before scheduling")
            return
        when = SendLaterDialog(self, item["subject"]).show(self)
        if when:
            self.send_at(item, when)

    def send_at(self, item, when):
        try:
            if item.get("inspector"):  # still open in a compose window
                mail = win32com.client.Dispatch("Outlook.Application").Inspectors.Item(
                    item["inspector"]).CurrentItem
            else:
                mail = outlook().GetItemFromID(item["id"], item["store"])
            mail.DeferredDeliveryTime = when.strftime("%m/%d/%Y %I:%M %p") if when else NEVER
            mail.Save()
            mail.Send()  # Outlook holds it in the Outbox until that time
            self.message = (f"“{clip(item['subject'], 28)}” sends {nice_time(when)}" if when
                            else f"Sending “{clip(item['subject'], 36)}”")
            log(f"Scheduled '{item['subject']}' for {when or 'now'}")
        except Exception as e:
            log(f"Schedule failed: {e}")
            messagebox.showerror("Couldn't Schedule", "Outlook rejected the change. Try again.")
        self.rescan()

    def unschedule(self, item):
        try:
            ns = outlook()
            mail = ns.GetItemFromID(item["id"], item["store"])
            mail.DeferredDeliveryTime = NEVER
            mail.Save()
            mail.Move(ns.GetStoreFromID(item["store"]).GetDefaultFolder(OL_DRAFTS))
            self.watched.pop(item["id"], None)
            self.message = f"“{clip(item['subject'], 32)}” moved to Drafts"
            log(f"Unscheduled '{item['subject']}'")
        except Exception as e:
            log(f"Move failed: {e}")
            messagebox.showerror("Couldn't Move Email", "Outlook rejected the change. Try again.")
        self.rescan()

    # ---- drawing
    def tick(self):
        if self.focus_t >= 1.0:
            self.draw()
        self.after(1000, self.tick)

    def draw(self):
        c = self.c
        c.delete("all")
        self.hits = []
        W, H = max(c.winfo_width(), 200), max(c.winfo_height(), 200)
        pad = 64
        now = dt.datetime.now()

        # everything below the top bar scrolls so the focused shelf stays in view (hero scrolls away)
        shelf_h, title_gap = CARD_H + 104, 48
        hero_top, hero_h = 84, 230
        shelves_top = hero_top + hero_h + 48
        if self.shelves:
            bottom = shelves_top + self.row * shelf_h + title_gap + CARD_H + 40
            top = shelves_top + self.row * shelf_h - 16
            if bottom - self.scroll > H - 44:
                self.scroll = bottom - (H - 44)
            if top - self.scroll < 84:
                self.scroll = max(0, top - 84)
            if self.row == 0:
                self.scroll = 0
        sy = -self.scroll

        sched = self.scheduled()
        ht = hero_top + sy
        rounded(c, pad, ht, W - pad, ht + hero_h, 20, fill=HERO, outline=LINE)
        if sched:
            nxt = sched[0]
            c.create_text(pad + 48, ht + 44, text="Up Next", fill=ACCENT_TEXT,
                          font=strong(11), anchor="w")
            c.create_text(pad + 48, ht + 88, text=clip(nxt["subject"], 32), fill=TEXT,
                          font=display(30), anchor="w")
            c.create_text(pad + 48, ht + 130, text=f"To {clip(nxt['to'], 40)}", fill=TEXT_2,
                          font=(FONT, 12), anchor="w")
            c.create_text(pad + 48, ht + 160, text=preview(nxt["body"], 72), fill=MUTED,
                          font=(FONT, 11), anchor="w")
            c.create_text(pad + 48, ht + 194, text=nice_time(nxt["when"]), fill=TEXT_2,
                          font=(FONT, 11), anchor="w")
            c.create_text(W - pad - 48, ht + 100, text=countdown(nxt["when"]), fill=TEXT,
                          font=(DISPLAY, 42), anchor="e")
            c.create_text(W - pad - 48, ht + 150,
                          text=f"{len(sched)} scheduled · PC stays awake until sent",
                          fill=MUTED, font=(FONT, 10), anchor="e")
        else:
            c.create_text(pad + 48, ht + 96, text="Nothing Scheduled", fill=TEXT,
                          font=display(30), anchor="w")
            c.create_text(pad + 48, ht + 140,
                          text=("Select an email and press Enter to schedule it" if self.items
                                else "Write a draft in Outlook, then press R"),
                          fill=TEXT_2, font=(FONT, 12), anchor="w")

        # shelves
        if not self.shelves:
            c.create_text(pad, shelves_top + sy + 20, text="Nothing to send",
                          fill=TEXT_2, font=(FONT, 12), anchor="w")
        focus_card = None
        per_view = max(1, int((W - 2 * pad + GAP) // (CARD_W + GAP)))
        for r, (name, rows) in enumerate(self.shelves):
            y = shelves_top + r * shelf_h + sy
            if y > H or y + shelf_h < 60:
                continue
            title = c.create_text(pad, y, text=name, fill=TEXT, font=strong(13), anchor="w")
            c.create_text(c.bbox(title)[2] + 10, y + 1, text=str(len(rows)), fill=MUTED,
                          font=(FONT, 11), anchor="w")
            off = self.offsets.get(name, 0)
            if r == self.row:
                off = min(max(off, self.col - per_view + 1), self.col)
                self.offsets[name] = off
            cy = y + title_gap
            for k, item in enumerate(rows[off:off + per_view + 1], start=off):  # +1 peeks offscreen
                x = pad + (k - off) * (CARD_W + GAP)
                self.hits.append((x, cy, x + CARD_W, cy + CARD_H, r, k))
                if (r, k) == (self.row, self.col):
                    focus_card = (item, x, cy, self.focus_t)
                    continue  # draw the focused card last, on top
                f = 1 - self.focus_t if (r, k) == self.prev_focus else 0.0
                self.card(item, x, cy, f)
        if focus_card:
            self.card(*focus_card)

        # top bar stays fixed above the scrolling content
        bar = BAR if self.scroll > 0 else BG
        c.create_rectangle(0, 0, W, 76, fill=bar, outline="")
        if self.scroll > 0:
            c.create_line(0, 76, W, 76, fill=LINE)
        c.create_text(pad, 40, text="Send Later", fill=TEXT, font=strong(15), anchor="w")
        x = c.bbox(c.create_text(W - pad, 40, text=now.strftime("%I:%M %p").lstrip("0"), fill=TEXT,
                                 font=(FONT, 15), anchor="e"))[0] - 32
        x = self.hint(x, 40, "T", "Light Mode" if self.theme == "dark" else "Dark Mode", right=True) - 24
        self.hint(x, 40, "A", f"After Sending: {self.after_done}", right=True)

        # footer: remote-style key hints, then the latest message
        c.create_rectangle(0, H - 48, W, H, fill=BAR, outline="")
        c.create_line(0, H - 48, W, H - 48, fill=LINE)
        x = pad
        for key, label in (("← →", "Move"), ("Enter", "Open"), ("R", "Rescan")):
            x = self.hint(x, H - 24, key, label) + 24
        if self.message:
            c.create_text(W - pad, H - 24, text=self.message, fill=TEXT_2, font=(FONT, 10), anchor="e")
        if self.dimmed:  # fade every colour toward a scrim, like a modal backdrop
            scrim = "#000000" if self.theme == "dark" else "#8E8E96"
            amount = 0.55 if self.theme == "dark" else 0.45
            for item in c.find_all():
                for opt in ("fill", "outline"):
                    try:
                        col = c.itemcget(item, opt)
                    except tk.TclError:
                        continue
                    if col.startswith("#") and len(col) == 7:
                        c.itemconfig(item, **{opt: mix(col, scrim, amount)})
            c.config(bg=mix(BG, scrim, amount))
        else:
            c.config(bg=BG)

    def hint(self, x, y, key, label, right=False):
        """A keycap plus its label; returns the far x edge. Keycaps are this app's signature."""
        c = self.c
        if right:
            t = c.create_text(x, y, text=label, fill=MUTED, font=(FONT, 10), anchor="e")
            x = c.bbox(t)[0] - 8
            k = c.create_text(x - 8, y, text=key, fill=TEXT_2, font=(FONT, 9), anchor="e")
            bx = c.bbox(k)
            box = rounded(c, bx[0] - 8, y - 11, x, y + 11, 6, fill=KEY, outline=LINE)
            c.tag_raise(k)
            return bx[0] - 8
        k = c.create_text(x + 8, y, text=key, fill=TEXT_2, font=(FONT, 9), anchor="w")
        bx = c.bbox(k)
        rounded(c, x, y - 11, bx[2] + 8, y + 11, 6, fill=KEY, outline=LINE)
        c.tag_raise(k)
        t = c.create_text(bx[2] + 16, y, text=label, fill=MUTED, font=(FONT, 10), anchor="w")
        return c.bbox(t)[2]

    def card(self, item, x, y, f):
        """Draw one email card; f is the focus amount 0..1 (zoom, lift and glow)."""
        c = self.c
        s = 1 + (FOCUS_SCALE - 1) * f
        w, h = CARD_W * s, CARD_H * s
        cx, cy = x + CARD_W / 2, y + CARD_H / 2 - 6 * f
        x1, y1, x2, y2 = cx - w / 2, cy - h / 2, cx + w / 2, cy + h / 2
        face = mix(CARD, CARD_FOCUS, f)
        if f > 0:
            for k in range(5, 0, -1):  # soft neutral shadow under the lifted card
                g = k * 3 * f
                rounded(c, x1 - g + 2, y1 - g + 12 * f, x2 + g - 2, y2 + g + 12 * f, 16 + g,
                        fill=mix(BG, HALO, (6 - k) / 6 * f), outline="")
        rounded(c, x1, y1, x2, y2, 14, fill=face, outline=mix(LINE, EDGE, f), width=1 + f)
        p = 20 * s
        av = 40 * s
        color = AVATAR[sum(map(ord, item["to"] or "?")) % len(AVATAR)]
        c.create_oval(x1 + p, y1 + p, x1 + p + av, y1 + p + av, fill=color, outline="")
        c.create_text(x1 + p + av / 2, y1 + p + av / 2, text=initials(item["to"]), fill="#FFFFFF",
                      font=strong(int(12 * s)))
        c.create_text(x1 + p + av + 12, y1 + p + 10 * s, text=clip(item["subject"], 22), fill=TEXT,
                      font=strong(int(12 * s)), anchor="w")
        c.create_text(x1 + p + av + 12, y1 + p + 30 * s, text=clip(item["to"] or "No Recipient", 28),
                      fill=TEXT_2, font=(FONT, int(10 * s)), anchor="w")
        c.create_text(x1 + p, y1 + p + av + 14 * s, text=preview(item["body"], 66) or "No message",
                      fill=MUTED, font=(FONT, int(10 * s)), anchor="nw", width=w - 2 * p)
        if item["kind"] == "outbox" and item["when"]:
            foot, color = countdown(item["when"]), TEXT
        elif item["kind"] == "outbox":
            foot, color = "Not Scheduled", WARN
        elif item["tagged"]:
            foot, color = "Tagged", ACCENT_TEXT
        else:
            foot, color = item["account"], MUTED
        c.create_text(x1 + p, y2 - 22 * s, text=clip(foot, 34), fill=color,
                      font=strong(int(10 * s)) if item["when"] else (FONT, int(10 * s)), anchor="w")

    # ---- background: keep awake, notice sends
    def watch(self):
        pythoncom.CoInitialize()
        last_nudge, sent_any = 0, False
        while True:
            try:
                ns = outlook()
                outbox_ids, pending = set(), []
                for store in ns.Stores:
                    try:
                        for it in store.GetDefaultFolder(OL_OUTBOX).Items:
                            outbox_ids.add(it.EntryID)
                            when = com_time(it.DeferredDeliveryTime)
                            if when:
                                pending.append(when)
                    except Exception:
                        pass
                if any(w <= dt.datetime.now() for w in pending):
                    ns.SendAndReceive(False)
                for eid, (subject, when) in list(self.watched.items()):
                    if eid not in outbox_ids and when <= dt.datetime.now():
                        self.watched.pop(eid)
                        sent_any = True
                        self.after(0, self.sent, subject)
                want = bool(pending)
            except Exception as e:
                log(f"Watch failed: {e}")
                want = self.awake
            if want != self.awake:
                self.awake = want
                keep_awake(want)
                log("Keep-awake " + ("ON" if want else "OFF"))
            if want and time.time() - last_nudge > 60:
                nudge()
                last_nudge = time.time()
            if sent_any and not want:
                sent_any = False
                self.finish()
            time.sleep(15)

    def sent(self, subject):
        log(f"Sent '{subject}'")
        self.message = f"“{clip(subject, 36)}” sent"
        try:
            hist = json.load(open(HISTORY_FILE, encoding="utf-8"))
        except (OSError, ValueError):
            hist = []
        hist.append({"subject": subject, "sent": dt.datetime.now().isoformat()})
        json.dump(hist[-200:], open(HISTORY_FILE, "w", encoding="utf-8"), indent=2)
        self.rescan()

    def auto_update(self):
        """Check GitHub for a newer build at start and every 6 hours."""
        time.sleep(5)
        while True:
            rel = updater.check()
            soon = dt.datetime.now() + dt.timedelta(minutes=10)
            busy = any(w <= soon for _, w in list(self.watched.values()))
            if rel and not busy:
                try:
                    log(f"Updating to v{rel[0]}…")
                    updater.install(rel[1])
                    log(f"Restarting into v{rel[0]}")
                    self.after(0, self.destroy)
                    return
                except Exception as e:
                    log(f"Update failed: {e}")
            time.sleep(6 * 3600 if not busy else 900)

    def finish(self):
        action = self.after_done
        if action == "Do Nothing":
            return
        log(f"All sent; {action.lower()} in 60 seconds")
        time.sleep(60)
        if action == "Shut Down":
            subprocess.run(["shutdown", "/s", "/t", "0"])
        else:
            subprocess.run(["rundll32.exe", "powrprof.dll,SetSuspendState", "0,1,0"])

    def close(self):
        if self.scheduled():
            sheet = Sheet(self, "Emails Are Scheduled",
                          "Outlook still sends them while it's open, but your PC may sleep.")
            actions = tk.Frame(sheet.body, bg=SURFACE)
            actions.pack(fill="x", pady=(8, 0))
            Button(actions, "Keep Open", lambda: sheet.done("keep")).pack(side="right")
            Button(actions, "Quit Anyway", lambda: sheet.done("quit"), kind="link").pack(side="right", padx=(0, 12))
            sheet.bind("<Return>", lambda e: sheet.done("keep"))
            if sheet.show(self) != "quit":
                return
        keep_awake(False)
        self.destroy()


if __name__ == "__main__":
    App().mainloop()
