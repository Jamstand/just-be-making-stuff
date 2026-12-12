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


# ------------------------------------------------------------- time picker

class SendLaterDialog(tk.Toplevel):
    """iMessage-style picker: quick choices plus a custom date and time."""

    def __init__(self, parent):
        super().__init__(parent)
        self.title("Send Later")
        self.resizable(False, False)
        self.result = None
        self.transient(parent)
        self.grab_set()

        now = dt.datetime.now()
        tomorrow = now.date() + dt.timedelta(days=1)
        monday = now.date() + dt.timedelta(days=(7 - now.weekday()) or 7)
        quick = [
            ("In 1 hour", now + dt.timedelta(hours=1)),
            ("Tonight, 9:00 PM", dt.datetime.combine(now.date(), dt.time(21))),
            ("Tomorrow, 8:00 AM", dt.datetime.combine(tomorrow, dt.time(8))),
            ("Monday, 8:00 AM", dt.datetime.combine(monday, dt.time(8))),
        ]
        ttk.Label(self, text="Send Later", font=("Segoe UI", 14, "bold")).pack(pady=(12, 6))
        for label, t in quick:
            if t > now:
                ttk.Button(self, text=f"{label}", width=34,
                           command=lambda t=t: self.done(t)).pack(padx=16, pady=2)

        box = ttk.LabelFrame(self, text="Pick a date and time")
        box.pack(padx=16, pady=10, fill="x")
        start = now + dt.timedelta(hours=1)
        self.days = [now.date() + dt.timedelta(days=i) for i in range(60)]
        self.day_cb = ttk.Combobox(box, state="readonly", width=16,
                                   values=[("Today" if i == 0 else "Tomorrow" if i == 1 else d.strftime("%a %b %d"))
                                           for i, d in enumerate(self.days)])
        self.day_cb.current(0 if start.date() == now.date() else 1)
        self.day_cb.grid(row=0, column=0, padx=4, pady=6)
        h12 = start.hour % 12 or 12
        self.hour = ttk.Spinbox(box, from_=1, to=12, width=3, wrap=True, format="%02.0f")
        self.hour.set(f"{h12:02d}")
        self.hour.grid(row=0, column=1)
        ttk.Label(box, text=":").grid(row=0, column=2)
        self.minute = ttk.Spinbox(box, from_=0, to=55, increment=5, width=3, wrap=True, format="%02.0f")
        self.minute.set(f"{(start.minute // 5) * 5:02d}")
        self.minute.grid(row=0, column=3)
        self.ampm = ttk.Combobox(box, state="readonly", width=4, values=["AM", "PM"])
        self.ampm.set("PM" if start.hour >= 12 else "AM")
        self.ampm.grid(row=0, column=4, padx=4)
        ttk.Button(box, text="Send at this time", command=self.custom).grid(
            row=1, column=0, columnspan=5, pady=(0, 6))
        ttk.Button(self, text="Cancel", command=self.destroy).pack(pady=(0, 12))
        self.wait_window()

    def custom(self):
        try:
            h = int(self.hour.get()) % 12 + (12 if self.ampm.get() == "PM" else 0)
            t = dt.datetime.combine(self.days[self.day_cb.current()], dt.time(h, int(self.minute.get())))
        except ValueError:
            messagebox.showerror("Send Later", "That time isn't valid.", parent=self)
            return
        if t <= dt.datetime.now():
            messagebox.showerror("Send Later", "Pick a time in the future.", parent=self)
            return
        self.done(t)

    def done(self, t):
        self.result = t.replace(second=0, microsecond=0)
        self.destroy()


# ------------------------------------------------------------- main window

class App(tk.Tk):
    def __init__(self):
        super().__init__()
        self.title(f"Send Later for Outlook  v{updater.VERSION}")
        self.geometry("720x560")
        try:
            self.jobs = json.load(open(JOBS_FILE, encoding="utf-8"))
        except (OSError, ValueError):
            self.jobs = []
        self.awake = False
        self.after_done = tk.StringVar(value="Do nothing")
        self.build()
        self.load_drafts()
        self.show_jobs()
        threading.Thread(target=self.watch, daemon=True).start()
        self.tick_clock()
        threading.Thread(target=self.auto_update, daemon=True).start()
        self.protocol("WM_DELETE_WINDOW", self.close)

    def build(self):
        top = ttk.Frame(self)
        top.pack(fill="x", padx=10, pady=(10, 0))
        self.clock = tk.StringVar()
        ttk.Label(top, textvariable=self.clock, font=("Segoe UI", 11, "bold")).pack(side="left")
        ttk.Button(top, text="Refresh drafts", command=self.load_drafts).pack(side="right")

        d = ttk.LabelFrame(self, text="Your Outlook drafts — pick one or more")
        d.pack(fill="both", expand=True, padx=10, pady=8)
        self.drafts = ttk.Treeview(d, columns=("to", "subject"), show="headings", height=8)
        self.drafts.heading("to", text="To")
        self.drafts.heading("subject", text="Subject")
        self.drafts.column("to", width=250)
        self.drafts.column("subject", width=420)
        self.drafts.pack(fill="both", expand=True)
        ttk.Button(d, text="Send Later…", command=self.schedule).pack(pady=6)

        s = ttk.LabelFrame(self, text="Scheduled")
        s.pack(fill="both", expand=True, padx=10)
        self.sched = ttk.Treeview(s, columns=("when", "subject", "status"), show="headings", height=6)
        for c, w in (("when", 190), ("subject", 330), ("status", 150)):
            self.sched.heading(c, text=c.title())
            self.sched.column(c, width=w)
        self.sched.pack(fill="both", expand=True)
        ttk.Button(s, text="Cancel selected (moves it back to Drafts)", command=self.cancel).pack(anchor="w", pady=4)

        b = ttk.Frame(self)
        b.pack(fill="x", padx=10, pady=8)
        ttk.Label(b, text="When everything has sent:").pack(side="left")
        for a in ("Do nothing", "Sleep", "Shut down"):
            ttk.Radiobutton(b, text=a, value=a, variable=self.after_done).pack(side="left", padx=4)
        self.status = tk.StringVar(value="PC stays awake and unlocked while emails are waiting.")
        ttk.Label(self, textvariable=self.status, foreground="#444").pack(fill="x", padx=10, pady=(0, 8))

    def tick_clock(self):
        self.clock.set(dt.datetime.now().strftime("%A %b %d, %I:%M:%S %p"))
        self.after(1000, self.tick_clock)

    def save(self):
        json.dump(self.jobs, open(JOBS_FILE, "w", encoding="utf-8"), indent=2)

    def load_drafts(self):
        self.drafts.delete(*self.drafts.get_children())
        try:
            for item in outlook().GetDefaultFolder(OL_DRAFTS).Items:
                if getattr(item, "Class", 0) == 43:  # mail item
                    self.drafts.insert("", "end", iid=item.EntryID,
                                       values=(item.To or "(no recipient)", item.Subject or "(no subject)"))
        except Exception as e:
            messagebox.showerror("Outlook", f"Couldn't read Outlook drafts.\nOpen classic Outlook and try again.\n\n{e}")

    def show_jobs(self):
        self.sched.delete(*self.sched.get_children())
        for i, j in enumerate(sorted(self.jobs, key=lambda j: j["when"])):
            self.sched.insert("", "end", iid=str(self.jobs.index(j)),
                              values=(nice_time(dt.datetime.fromisoformat(j["when"])), j["subject"], j["status"]))

    def schedule(self):
        picked = self.drafts.selection()
        if not picked:
            messagebox.showinfo("Send Later", "Pick a draft first.")
            return
        dlg = SendLaterDialog(self)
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
        self.status.set(f"Scheduled for {nice_time(when)}. Leave Outlook and this app open.")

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
                            j["status"] = "sent ✓"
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
