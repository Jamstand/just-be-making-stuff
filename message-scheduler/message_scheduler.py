"""Send Later for Outlook (Windows).

Pick emails you've already written in Outlook's Drafts folder, choose when to
send them (like iMessage "Send Later"), and the app keeps the PC awake and
unlocked until they've gone out. Times follow the Windows clock.
"""

import ctypes
import datetime as dt
import json
import os
import subprocess
import threading
import time
import tkinter as tk
from tkinter import messagebox, ttk

import pythoncom
import win32com.client

import updater

APP_DIR = os.path.join(os.environ.get("APPDATA", os.path.expanduser("~")), "SendLater")
JOBS_FILE = os.path.join(APP_DIR, "scheduled.json")
LOG_FILE = os.path.join(APP_DIR, "log.txt")
os.makedirs(APP_DIR, exist_ok=True)

OL_DRAFTS, OL_OUTBOX, OL_SENT = 16, 4, 5
ES_CONTINUOUS, ES_SYSTEM, ES_DISPLAY = 0x80000000, 0x1, 0x2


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


def nice_time(t):
    today = dt.date.today()
    if t.date() == today:
        day = "Today"
    elif t.date() == today + dt.timedelta(days=1):
        day = "Tomorrow"
    else:
        day = t.strftime("%a %b %d")
    return f"{day} at {t.strftime('%I:%M %p').lstrip('0')}"


# ------------------------------------------------------------- look

BG = "#F6F6F7"        # window
SURFACE = "#FFFFFF"   # lists and the picker
LINE = "#E3E3E7"      # hairlines
TEXT = "#1C1C21"
TEXT_2 = "#5C5C66"
MUTED = "#8C8C96"
ACCENT = "#2F5BD3"
ACCENT_HOVER = "#2850BD"
SELECT = "#E9EEFB"
FONT = "Segoe UI"
DOTS = {"waiting": "#D9931F", "sent": "#2E9D5B", "stuck": "#D0453B", "cancelled": "#A9A9B2"}
STATUS_TEXT = {"waiting": "Waiting", "sent": "Sent", "sent ✓": "Sent",
               "stuck in Outbox": "Stuck in Outbox", "cancelled": "Cancelled"}


def status_key(status):
    return {"sent ✓": "sent", "stuck in Outbox": "stuck"}.get(status, status)


def apply_style(root):
    root.configure(bg=BG)
    s = ttk.Style(root)
    s.theme_use("clam")
    s.configure(".", background=BG, foreground=TEXT, font=(FONT, 10), borderwidth=0)
    s.configure("Treeview", background=SURFACE, fieldbackground=SURFACE, foreground=TEXT,
                rowheight=34, borderwidth=0, font=(FONT, 10))
    s.map("Treeview", background=[("selected", SELECT)], foreground=[("selected", TEXT)])
    s.configure("Treeview.Heading", background=SURFACE, foreground=MUTED, font=(FONT, 9),
                relief="flat", padding=(8, 6), borderwidth=0)
    s.map("Treeview.Heading", background=[("active", SURFACE)])
    s.layout("Treeview", [("Treeview.treearea", {"sticky": "nswe"})])
    s.configure("TCombobox", fieldbackground=SURFACE, background=SURFACE, foreground=TEXT,
                arrowcolor=TEXT_2, bordercolor=LINE, lightcolor=SURFACE, darkcolor=SURFACE, padding=6)
    s.map("TCombobox", fieldbackground=[("readonly", SURFACE)], selectbackground=[("readonly", SURFACE)],
          selectforeground=[("readonly", TEXT)], bordercolor=[("focus", ACCENT)])
    s.configure("TSpinbox", fieldbackground=SURFACE, background=SURFACE, foreground=TEXT,
                arrowcolor=TEXT_2, bordercolor=LINE, lightcolor=SURFACE, darkcolor=SURFACE, padding=6)
    s.map("TSpinbox", bordercolor=[("focus", ACCENT)])
    root.option_add("*TCombobox*Listbox.font", (FONT, 10))
    root.option_add("*TCombobox*Listbox.selectBackground", SELECT)
    root.option_add("*TCombobox*Listbox.selectForeground", TEXT)


def dot_image(color, size=10):
    img = tk.PhotoImage(width=size, height=size)
    r = (size - 1) / 2
    for y in range(size):
        for x in range(size):
            if (x - r) ** 2 + (y - r) ** 2 <= (r - 0.6) ** 2 + 0.6:
                img.put(color, (x, y))
    return img


class Button(tk.Label):
    """Flat button: 'primary' (accent fill) or 'link' (text only)."""

    def __init__(self, parent, text, command, kind="primary", **kw):
        primary = kind == "primary"
        self.colors = (ACCENT, ACCENT_HOVER) if primary else (parent["bg"], parent["bg"])
        self.fg = ("#FFFFFF", "#FFFFFF") if primary else (TEXT_2, ACCENT)
        super().__init__(parent, text=text, bg=self.colors[0], fg=self.fg[0], cursor="hand2",
                         font=(FONT, 10, "bold" if primary else "normal"),
                         padx=16 if primary else 4, pady=8 if primary else 4, **kw)
        self.command = command
        self.bind("<Enter>", lambda e: self.config(bg=self.colors[1], fg=self.fg[1]))
        self.bind("<Leave>", lambda e: self.config(bg=self.colors[0], fg=self.fg[0]))
        self.bind("<Button-1>", lambda e: self.command())


def card(parent):
    """White surface with a 1px hairline border."""
    outer = tk.Frame(parent, bg=LINE, padx=1, pady=1)
    inner = tk.Frame(outer, bg=SURFACE)
    inner.pack(fill="both", expand=True)
    return outer, inner


def section_title(parent, title, hint=""):
    row = tk.Frame(parent, bg=BG)
    tk.Label(row, text=title, bg=BG, fg=TEXT, font=(FONT, 12, "bold")).pack(side="left")
    if hint:
        tk.Label(row, text=hint, bg=BG, fg=MUTED, font=(FONT, 9)).pack(side="left", padx=(8, 0), pady=(3, 0))
    return row


# ------------------------------------------------------------- time picker

class SendLaterDialog(tk.Toplevel):
    """iMessage-style picker: quick choices plus a custom date and time."""

    def __init__(self, parent, count=1):
        super().__init__(parent, bg=SURFACE)
        self.title("Send Later")
        self.resizable(False, False)
        self.result = None
        self.transient(parent)

        now = dt.datetime.now()
        tomorrow = now.date() + dt.timedelta(days=1)
        monday = now.date() + dt.timedelta(days=(7 - now.weekday()) or 7)
        quick = [
            ("In 1 hour", now + dt.timedelta(hours=1)),
            ("Tonight", dt.datetime.combine(now.date(), dt.time(21))),
            ("Tomorrow morning", dt.datetime.combine(tomorrow, dt.time(8))),
            ("Monday morning", dt.datetime.combine(monday, dt.time(8))),
        ]

        body = tk.Frame(self, bg=SURFACE, padx=24, pady=20)
        body.pack(fill="both")
        tk.Label(body, text="Send Later", bg=SURFACE, fg=TEXT, font=(FONT, 16, "bold")).pack(anchor="w")
        what = "this email" if count == 1 else f"these {count} emails"
        tk.Label(body, text=f"Choose when to send {what}", bg=SURFACE, fg=TEXT_2,
                 font=(FONT, 10)).pack(anchor="w", pady=(2, 16))

        for label, t in quick:
            if t <= now:
                continue
            row = tk.Frame(body, bg=SURFACE, cursor="hand2")
            row.pack(fill="x")
            a = tk.Label(row, text=label, bg=SURFACE, fg=TEXT, font=(FONT, 11), anchor="w", pady=10, padx=8)
            a.pack(side="left")
            b = tk.Label(row, text=nice_time(t), bg=SURFACE, fg=MUTED, font=(FONT, 10), pady=10, padx=8)
            b.pack(side="right")
            for w in (row, a, b):
                w.bind("<Enter>", lambda e, ws=(row, a, b): [x.config(bg=SELECT) for x in ws])
                w.bind("<Leave>", lambda e, ws=(row, a, b): [x.config(bg=SURFACE) for x in ws])
                w.bind("<Button-1>", lambda e, t=t: self.done(t))

        tk.Frame(body, bg=LINE, height=1).pack(fill="x", pady=16)
        tk.Label(body, text="Pick a date and time", bg=SURFACE, fg=TEXT_2,
                 font=(FONT, 10)).pack(anchor="w", pady=(0, 8))

        pick = tk.Frame(body, bg=SURFACE)
        pick.pack(anchor="w")
        start = now + dt.timedelta(hours=1)
        self.days = [now.date() + dt.timedelta(days=i) for i in range(60)]
        self.day_cb = ttk.Combobox(pick, state="readonly", width=13, values=[
            ("Today" if i == 0 else "Tomorrow" if i == 1 else d.strftime("%a, %b %d"))
            for i, d in enumerate(self.days)])
        self.day_cb.current(0 if start.date() == now.date() else 1)
        self.day_cb.pack(side="left")
        self.hour = ttk.Spinbox(pick, from_=1, to=12, width=3, wrap=True, format="%02.0f")
        self.hour.set(f"{start.hour % 12 or 12:02d}")
        self.hour.pack(side="left", padx=(8, 0))
        tk.Label(pick, text=":", bg=SURFACE, fg=TEXT_2, font=(FONT, 11)).pack(side="left", padx=2)
        self.minute = ttk.Spinbox(pick, from_=0, to=55, increment=5, width=3, wrap=True, format="%02.0f")
        self.minute.set(f"{(start.minute // 5) * 5:02d}")
        self.minute.pack(side="left")
        self.ampm = ttk.Combobox(pick, state="readonly", width=4, values=["AM", "PM"])
        self.ampm.set("PM" if start.hour >= 12 else "AM")
        self.ampm.pack(side="left", padx=(8, 0))

        actions = tk.Frame(body, bg=SURFACE)
        actions.pack(fill="x", pady=(24, 0))
        Button(actions, "Schedule", self.custom).pack(side="right")
        Button(actions, "Cancel", self.destroy, kind="link").pack(side="right", padx=(0, 12))
        self.bind("<Escape>", lambda e: self.destroy())
        self.bind("<Return>", lambda e: self.custom())

        self.update_idletasks()
        x = parent.winfo_rootx() + (parent.winfo_width() - self.winfo_width()) // 2
        y = parent.winfo_rooty() + 60
        self.geometry(f"+{max(x, 0)}+{max(y, 0)}")
        self.grab_set()
        self.wait_window()

    def custom(self):
        try:
            h = int(self.hour.get()) % 12 + (12 if self.ampm.get() == "PM" else 0)
            t = dt.datetime.combine(self.days[self.day_cb.current()], dt.time(h, int(self.minute.get())))
        except ValueError:
            messagebox.showerror("Send Later", "That time isn't valid", parent=self)
            return
        if t <= dt.datetime.now():
            messagebox.showerror("Send Later", "Pick a time in the future", parent=self)
            return
        self.done(t)

    def done(self, t):
        self.result = t.replace(second=0, microsecond=0)
        self.destroy()


# ------------------------------------------------------------- main window

class App(tk.Tk):
    def __init__(self):
        super().__init__()
        self.title(f"Send Later for Outlook  ·  v{updater.VERSION}")
        self.geometry("760x680")
        self.minsize(640, 560)
        try:
            self.jobs = json.load(open(JOBS_FILE, encoding="utf-8"))
        except (OSError, ValueError):
            self.jobs = []
        self.awake = False
        self.after_done = tk.StringVar(value="Do nothing")
        apply_style(self)
        self.dots = {k: dot_image(c) for k, c in DOTS.items()}
        self.build()
        self.load_drafts()
        self.show_jobs()
        threading.Thread(target=self.watch, daemon=True).start()
        self.tick_clock()
        threading.Thread(target=self.auto_update, daemon=True).start()
        self.protocol("WM_DELETE_WINDOW", self.close)

    def build(self):
        page = tk.Frame(self, bg=BG, padx=24, pady=20)
        page.pack(fill="both", expand=True)

        # footer
        foot = tk.Frame(page, bg=BG)
        foot.pack(side="bottom", fill="x", pady=(16, 0))
        tk.Label(foot, text="After sending", bg=BG, fg=TEXT_2, font=(FONT, 10)).pack(side="left")
        ttk.Combobox(foot, textvariable=self.after_done, state="readonly", width=12,
                     values=["Do nothing", "Sleep", "Shut down"]).pack(side="left", padx=(8, 0))
        self.status = tk.StringVar(value="PC stays awake while emails are waiting")
        tk.Label(foot, textvariable=self.status, bg=BG, fg=MUTED, font=(FONT, 9)).pack(side="right")

        # header: the clock and the next send
        head = tk.Frame(page, bg=BG)
        head.pack(fill="x")
        self.clock = tk.StringVar()
        self.date = tk.StringVar()
        self.next_send = tk.StringVar()
        left = tk.Frame(head, bg=BG)
        left.pack(side="left")
        tk.Label(left, textvariable=self.clock, bg=BG, fg=TEXT, font=(FONT, 24)).pack(anchor="w")
        tk.Label(left, textvariable=self.date, bg=BG, fg=TEXT_2, font=(FONT, 10)).pack(anchor="w")
        right = tk.Frame(head, bg=BG)
        right.pack(side="right", anchor="s")
        tk.Label(right, text="Next send", bg=BG, fg=MUTED, font=(FONT, 9)).pack(anchor="e")
        tk.Label(right, textvariable=self.next_send, bg=BG, fg=TEXT, font=(FONT, 11)).pack(anchor="e")

        # drafts
        row = section_title(page, "Drafts", "Select one or more")
        row.pack(fill="x", pady=(24, 8))
        Button(row, "Refresh", self.load_drafts, kind="link").pack(side="right")
        outer, inner = card(page)
        outer.pack(fill="both", expand=True)
        self.drafts = ttk.Treeview(inner, columns=("to", "subject"), show="headings", height=5)
        self.drafts.heading("to", text="To", anchor="w")
        self.drafts.heading("subject", text="Subject", anchor="w")
        self.drafts.column("to", width=240, anchor="w")
        self.drafts.column("subject", width=440, anchor="w")
        self.drafts.pack(fill="both", expand=True, padx=8, pady=(4, 8))
        self.drafts.bind("<Double-1>", lambda e: self.schedule())
        act = tk.Frame(page, bg=BG)
        act.pack(fill="x", pady=(12, 0))
        Button(act, "Send Later…", self.schedule).pack(side="right")

        # scheduled
        row = section_title(page, "Scheduled")
        row.pack(fill="x", pady=(20, 8))
        Button(row, "Move back to Drafts", self.cancel, kind="link").pack(side="right")
        outer, inner = card(page)
        outer.pack(fill="both", expand=True)
        self.sched = ttk.Treeview(inner, columns=("when", "subject", "status"), show="tree headings", height=4)
        self.sched.column("#0", width=28, stretch=False)
        for c, w, title in (("when", 200, "When"), ("subject", 330, "Subject"), ("status", 130, "Status")):
            self.sched.heading(c, text=title, anchor="w")
            self.sched.column(c, width=w, anchor="w")
        self.sched.pack(fill="both", expand=True, padx=8, pady=(4, 8))

    def tick_clock(self):
        now = dt.datetime.now()
        self.clock.set(now.strftime("%I:%M:%S %p").lstrip("0"))
        self.date.set(now.strftime("%A, %B %d").replace(" 0", " "))
        waiting = sorted(j["when"] for j in self.jobs if j["status"] == "waiting")
        self.next_send.set(nice_time(dt.datetime.fromisoformat(waiting[0])) if waiting else "Nothing scheduled")
        self.after(1000, self.tick_clock)

    def save(self):
        json.dump(self.jobs, open(JOBS_FILE, "w", encoding="utf-8"), indent=2)

    def load_drafts(self):
        self.drafts.delete(*self.drafts.get_children())
        try:
            for item in outlook().GetDefaultFolder(OL_DRAFTS).Items:
                if getattr(item, "Class", 0) == 43:  # mail item
                    self.drafts.insert("", "end", iid=item.EntryID,
                                       values=(item.To or "No recipient", item.Subject or "No subject"))
        except Exception as e:
            messagebox.showerror("Outlook", f"Couldn't read Outlook drafts\nOpen classic Outlook and try again\n\n{e}")

    def show_jobs(self):
        self.sched.delete(*self.sched.get_children())
        for j in sorted(self.jobs, key=lambda j: j["when"], reverse=False):
            key = status_key(j["status"])
            self.sched.insert("", "end", iid=str(self.jobs.index(j)), image=self.dots.get(key, ""),
                              values=(nice_time(dt.datetime.fromisoformat(j["when"])), j["subject"],
                                      STATUS_TEXT.get(j["status"], j["status"])))

    def schedule(self):
        picked = self.drafts.selection()
        if not picked:
            messagebox.showinfo("Send Later", "Select a draft first")
            return
        dlg = SendLaterDialog(self, count=len(picked))
        if not dlg.result:
            return
        when = dlg.result
        ns = outlook()
        for entry_id in picked:
            mail = ns.GetItemFromID(entry_id)
            if not mail.To:
                messagebox.showerror("Send Later", f"'{mail.Subject}' has no recipient. Skipped.")
                continue
            subject = mail.Subject or "(no subject)"
            # Outlook itself holds it in the Outbox until this time.
            mail.DeferredDeliveryTime = when.strftime("%m/%d/%Y %I:%M %p")
            mail.Save()
            mail.Send()
            self.jobs.append({"subject": subject, "when": when.isoformat(), "status": "waiting"})
            log(f"Scheduled '{subject}' for {when:%Y-%m-%d %H:%M}")
        self.save()
        self.load_drafts()
        self.show_jobs()
        self.status.set(f"Scheduled for {nice_time(when)} · keep Outlook open")

    def cancel(self):
        ns = outlook()
        outbox = ns.GetDefaultFolder(OL_OUTBOX)
        drafts = ns.GetDefaultFolder(OL_DRAFTS)
        for iid in self.sched.selection():
            job = self.jobs[int(iid)]
            if job["status"] != "waiting":
                continue
            for item in list(outbox.Items):
                if (item.Subject or "(no subject)") == job["subject"]:
                    item.DeferredDeliveryTime = "1/1/4501"
                    item.Move(drafts)
                    break
            job["status"] = "cancelled"
            log(f"Cancelled '{job['subject']}'")
        self.save()
        self.load_drafts()
        self.show_jobs()

    # ---- background: keep awake, confirm sent
    def watch(self):
        pythoncom.CoInitialize()
        last_nudge = 0
        while True:
            waiting = [j for j in self.jobs if j["status"] == "waiting"]
            if bool(waiting) != self.awake:
                self.awake = bool(waiting)
                keep_awake(self.awake)
                log("Keep-awake " + ("ON" if self.awake else "OFF"))
            if waiting and time.time() - last_nudge > 60:
                nudge()
                last_nudge = time.time()

            due = [j for j in waiting if dt.datetime.fromisoformat(j["when"]) <= dt.datetime.now()]
            if due:
                try:
                    ns = outlook()
                    ns.SendAndReceive(False)
                    outbox = {(i.Subject or "(no subject)") for i in ns.GetDefaultFolder(OL_OUTBOX).Items}
                    for j in due:
                        if j["subject"] not in outbox:
                            j["status"] = "sent"
                            self.after(0, self.status.set, log(f"Sent '{j['subject']}'"))
                        elif dt.datetime.now() - dt.datetime.fromisoformat(j["when"]) > dt.timedelta(minutes=15):
                            j["status"] = "stuck in Outbox"
                            log(f"Still in Outbox after 15 min: '{j['subject']}'")
                    self.save()
                    self.after(0, self.show_jobs)
                    if not any(j["status"] == "waiting" for j in self.jobs):
                        self.finish()
                except Exception as e:
                    log(f"Check failed: {e}")
            time.sleep(15)

    def auto_update(self):
        """Check GitHub for a newer build at start and every 6 hours."""
        time.sleep(5)
        while True:
            rel = updater.check()
            soon = dt.datetime.now() + dt.timedelta(minutes=10)
            busy = any(j["status"] == "waiting" and dt.datetime.fromisoformat(j["when"]) <= soon
                       for j in self.jobs)
            if rel and not busy:
                try:
                    self.after(0, self.status.set, log(f"Updating to v{rel[0]}…"))
                    updater.install(rel[1])
                    log(f"Restarting into v{rel[0]}")
                    self.after(0, self.destroy)
                    return
                except Exception as e:
                    log(f"Update failed: {e}")
            time.sleep(6 * 3600 if not busy else 900)

    def finish(self):
        action = self.after_done.get()
        if action == "Do nothing":
            return
        log(f"All sent; {action.lower()} in 60 seconds")
        keep_awake(False)
        self.awake = False
        time.sleep(60)
        if action == "Shut down":
            subprocess.run(["shutdown", "/s", "/t", "0"])
        else:
            subprocess.run(["rundll32.exe", "powrprof.dll,SetSuspendState", "0,1,0"])

    def close(self):
        if any(j["status"] == "waiting" for j in self.jobs) and not messagebox.askyesno(
                "Emails waiting",
                "Emails are still scheduled. Outlook can only send them if it's open and the PC is awake.\n"
                "Close this app anyway?"):
            return
        keep_awake(False)
        self.destroy()


if __name__ == "__main__":
    App().mainloop()
