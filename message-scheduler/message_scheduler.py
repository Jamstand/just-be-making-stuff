"""Message Scheduler for Windows.

Schedules Microsoft Teams chat messages, Teams channel posts and Outlook emails,
keeps the PC awake (no sleep, no idle lock) until everything is sent, can take a
screenshot after each send, writes a log, and can sleep or shut down afterwards.
"""

import ctypes
import datetime as dt
import json
import os
import subprocess
import threading
import time
import tkinter as tk
import urllib.parse
import uuid
from tkinter import messagebox, ttk

import pyautogui
import pyperclip

APP_DIR = os.path.join(os.environ.get("APPDATA", os.path.expanduser("~")), "MessageScheduler")
SHOT_DIR = os.path.join(APP_DIR, "screenshots")
QUEUE_FILE = os.path.join(APP_DIR, "queue.json")
SETTINGS_FILE = os.path.join(APP_DIR, "settings.json")
LOG_FILE = os.path.join(APP_DIR, "log.txt")
os.makedirs(SHOT_DIR, exist_ok=True)

TYPES = ["Teams chat", "Teams channel post", "Outlook email"]
AFTER = ["Do nothing", "Sleep", "Shut down"]
TIME_FMT = "%Y-%m-%d %H:%M"

pyautogui.FAILSAFE = False  # a stray mouse in the corner must not abort a send

# ---------------------------------------------------------------- helpers

def log(text):
    line = f"[{dt.datetime.now():%Y-%m-%d %H:%M:%S}] {text}"
    with open(LOG_FILE, "a", encoding="utf-8") as f:
        f.write(line + "\n")
    return line


def load_json(path, default):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return default


def save_json(path, data):
    with open(path, "w", encoding="utf-8") as f:
        json.dump(data, f, indent=2)


ES_CONTINUOUS = 0x80000000
ES_SYSTEM_REQUIRED = 0x00000001
ES_DISPLAY_REQUIRED = 0x00000002


def keep_awake(on):
    """Stop Windows from sleeping or turning the screen off (which can lock it)."""
    flags = ES_CONTINUOUS | (ES_SYSTEM_REQUIRED | ES_DISPLAY_REQUIRED if on else 0)
    ctypes.windll.kernel32.SetThreadExecutionState(flags)


def nudge_input():
    """Press F15 (a key nothing uses) so the idle lock timer resets."""
    pyautogui.press("f15")


def screenshot(tag):
    path = os.path.join(SHOT_DIR, f"{dt.datetime.now():%Y%m%d_%H%M%S}_{tag}.png")
    pyautogui.screenshot(path)
    return path


def focus_teams():
    """Bring the Teams window to the front."""
    for title in ("Microsoft Teams", "Teams"):
        wins = [w for w in pyautogui.getWindowsWithTitle(title) if w.title]
        if wins:
            w = wins[0]
            try:
                if w.isMinimized:
                    w.restore()
                w.activate()
            except Exception:
                pass
            return True
    return False


def click_or_enter(pos):
    """Click the recorded Send button, or press Enter if none was recorded."""
    if pos:
        pyautogui.click(pos[0], pos[1])
    else:
        pyautogui.press("enter")


# ---------------------------------------------------------------- senders

def send_teams_chat(job, settings):
    users = ",".join(u.strip() for u in job["to"].split(",") if u.strip())
    link = "msteams:/l/chat/0/0?users=" + urllib.parse.quote(users, safe=",@")
    os.startfile(link)
    time.sleep(settings["wait_seconds"])
    focus_teams()
    time.sleep(1)
    box = settings.get("chat_box_pos")
    if box:
        pyautogui.click(*box)
    time.sleep(0.5)
    pyperclip.copy(job["message"])
    pyautogui.hotkey("ctrl", "v")
    time.sleep(1)
    click_or_enter(settings.get("send_button_pos"))


def send_teams_channel(job, settings):
    os.startfile(job["to"].strip().replace("https://teams.microsoft.com", "msteams:"))
    time.sleep(settings["wait_seconds"])
    focus_teams()
    time.sleep(1)
    box = settings.get("channel_box_pos")
    if not box:
        raise RuntimeError("Record the channel 'Start a post' box position first (Settings).")
    pyautogui.click(*box)
    time.sleep(1.5)
    pyperclip.copy(job["message"])
    pyautogui.hotkey("ctrl", "v")
    time.sleep(1)
    click_or_enter(settings.get("channel_send_pos"))


def send_outlook(job, settings):
    import win32com.client  # only needed for email

    outlook = win32com.client.Dispatch("Outlook.Application")
    mail = outlook.CreateItem(0)
    mail.To = job["to"].replace(",", ";")
    mail.Subject = job.get("subject", "")
    mail.Body = job["message"]
    mail.Send()


SENDERS = {
    "Teams chat": send_teams_chat,
    "Teams channel post": send_teams_channel,
    "Outlook email": send_outlook,
}

# ---------------------------------------------------------------- app


class App(tk.Tk):
    def __init__(self):
        super().__init__()
        self.title("Message Scheduler")
        self.geometry("760x640")
        self.queue = load_json(QUEUE_FILE, [])
        self.settings = {"wait_seconds": 12, **load_json(SETTINGS_FILE, {})}
        self.lock = threading.Lock()
        self.awake = False
        self._build()
        self.refresh()
        threading.Thread(target=self.worker, daemon=True).start()
        self.protocol("WM_DELETE_WINDOW", self.on_close)

    # ---- UI
    def _build(self):
        f = ttk.LabelFrame(self, text="New message")
        f.pack(fill="x", padx=10, pady=8)

        ttk.Label(f, text="Send as").grid(row=0, column=0, sticky="w")
        self.type_var = tk.StringVar(value=TYPES[0])
        for i, t in enumerate(TYPES):
            ttk.Radiobutton(f, text=t, value=t, variable=self.type_var,
                            command=self._type_changed).grid(row=0, column=1 + i, sticky="w")

        self.to_label = ttk.Label(f, text="To (emails, comma-separated)")
        self.to_label.grid(row=1, column=0, sticky="w")
        self.to_entry = ttk.Entry(f, width=70)
        self.to_entry.grid(row=1, column=1, columnspan=3, sticky="we", pady=2)

        ttk.Label(f, text="Subject (email only)").grid(row=2, column=0, sticky="w")
        self.subject_entry = ttk.Entry(f, width=70)
        self.subject_entry.grid(row=2, column=1, columnspan=3, sticky="we", pady=2)

        ttk.Label(f, text="Message").grid(row=3, column=0, sticky="nw")
        self.msg_text = tk.Text(f, height=6, width=70, wrap="word")
        self.msg_text.grid(row=3, column=1, columnspan=3, sticky="we", pady=2)

        ttk.Label(f, text="Send at (YYYY-MM-DD HH:MM)").grid(row=4, column=0, sticky="w")
        self.time_entry = ttk.Entry(f, width=20)
        self.time_entry.insert(0, (dt.datetime.now() + dt.timedelta(hours=1)).strftime(TIME_FMT))
        self.time_entry.grid(row=4, column=1, sticky="w", pady=2)

        self.shot_var = tk.BooleanVar(value=True)
        ttk.Checkbutton(f, text="Screenshot after sending", variable=self.shot_var).grid(row=4, column=2, sticky="w")

        b = ttk.Frame(f)
        b.grid(row=5, column=0, columnspan=4, sticky="w", pady=4)
        ttk.Button(b, text="Add to schedule", command=self.add).pack(side="left")
        ttk.Button(b, text="Send now (test)", command=self.send_now).pack(side="left", padx=6)

        q = ttk.LabelFrame(self, text="Scheduled")
        q.pack(fill="both", expand=True, padx=10)
        cols = ("when", "type", "to", "status")
        self.tree = ttk.Treeview(q, columns=cols, show="headings", height=7)
        for c, w in zip(cols, (130, 130, 280, 160)):
            self.tree.heading(c, text=c.title())
            self.tree.column(c, width=w)
        self.tree.pack(fill="both", expand=True)
        ttk.Button(q, text="Remove selected", command=self.remove).pack(anchor="w", pady=4)

        s = ttk.LabelFrame(self, text="Settings")
        s.pack(fill="x", padx=10, pady=8)
        ttk.Label(s, text="When everything is sent:").grid(row=0, column=0, sticky="w")
        self.after_var = tk.StringVar(value=self.settings.get("after", AFTER[0]))
        for i, a in enumerate(AFTER):
            ttk.Radiobutton(s, text=a, value=a, variable=self.after_var,
                            command=self._save_settings).grid(row=0, column=1 + i, sticky="w")
        self.awake_var = tk.BooleanVar(value=self.settings.get("keep_awake", True))
        ttk.Checkbutton(s, text="Keep PC awake and unlocked while messages are waiting",
                        variable=self.awake_var, command=self._save_settings).grid(row=1, column=0, columnspan=4, sticky="w")

        r = ttk.Frame(s)
        r.grid(row=2, column=0, columnspan=4, sticky="w", pady=4)
        ttk.Label(r, text="Record mouse positions (optional; Enter is used if blank):").pack(side="left")
        for key, label in (("chat_box_pos", "Chat box"), ("send_button_pos", "Chat Send"),
                           ("channel_box_pos", "Channel 'Start a post'"), ("channel_send_pos", "Channel Send")):
            ttk.Button(r, text=label, command=lambda k=key, l=label: self.record(k, l)).pack(side="left", padx=2)
        ttk.Button(r, text="Clear", command=self.clear_positions).pack(side="left", padx=2)

        self.status = tk.StringVar(value="Ready. Log: " + LOG_FILE)
        ttk.Label(self, textvariable=self.status, foreground="#444").pack(fill="x", padx=10, pady=(0, 8))
        self._type_changed()

    def _type_changed(self):
        t = self.type_var.get()
        self.to_label.config(text={
            "Teams chat": "To (emails, comma-separated)",
            "Teams channel post": "Channel link (… > Get link to channel)",
            "Outlook email": "To (emails, comma-separated)",
        }[t])
        self.subject_entry.config(state="normal" if t == "Outlook email" else "disabled")

    def _save_settings(self):
        self.settings["after"] = self.after_var.get()
        self.settings["keep_awake"] = self.awake_var.get()
        save_json(SETTINGS_FILE, self.settings)

    def set_status(self, text):
        self.after(0, self.status.set, text)

    def refresh(self):
        self.tree.delete(*self.tree.get_children())
        for j in sorted(self.queue, key=lambda j: j["when"]):
            self.tree.insert("", "end", iid=j["id"], values=(j["when"], j["type"], j["to"][:60], j["status"]))

    # ---- actions
    def _read_form(self):
        job = {
            "id": uuid.uuid4().hex,
            "type": self.type_var.get(),
            "to": self.to_entry.get().strip(),
            "subject": self.subject_entry.get().strip(),
            "message": self.msg_text.get("1.0", "end").rstrip(),
            "when": self.time_entry.get().strip(),
            "screenshot": self.shot_var.get(),
            "status": "waiting",
        }
        if not job["to"] or not job["message"]:
            raise ValueError("Fill in the recipient and the message.")
        dt.datetime.strptime(job["when"], TIME_FMT)
        return job

    def add(self):
        try:
            job = self._read_form()
        except ValueError as e:
            messagebox.showerror("Check the form", f"{e}\nTime format: YYYY-MM-DD HH:MM")
            return
        with self.lock:
            self.queue.append(job)
            save_json(QUEUE_FILE, self.queue)
        self.refresh()
        self.set_status(log(f"Scheduled {job['type']} to {job['to']} at {job['when']}"))

    def send_now(self):
        try:
            job = self._read_form()
        except ValueError as e:
            messagebox.showerror("Check the form", str(e))
            return
        if not messagebox.askyesno("Send now", "Send this message right now as a test?"):
            return
        job["when"] = dt.datetime.now().strftime(TIME_FMT)
        threading.Thread(target=self.run_job, args=(job,), daemon=True).start()

    def remove(self):
        ids = set(self.tree.selection())
        with self.lock:
            self.queue = [j for j in self.queue if j["id"] not in ids]
            save_json(QUEUE_FILE, self.queue)
        self.refresh()

    def record(self, key, label):
        if not messagebox.askokcancel(
                "Record position",
                f"After you press OK, you have 5 seconds to put the mouse over '{label}' in Teams and keep it still."):
            return

        def grab():
            pos = pyautogui.position()
            self.settings[key] = [pos.x, pos.y]
            self._save_settings()
            self.set_status(log(f"Recorded {label} at {pos.x},{pos.y}"))
            self.bell()
        self.after(5000, grab)

    def clear_positions(self):
        for k in ("chat_box_pos", "send_button_pos", "channel_box_pos", "channel_send_pos"):
            self.settings.pop(k, None)
        self._save_settings()
        self.set_status("Cleared recorded positions.")

    # ---- sending
    def run_job(self, job):
        self.set_status(log(f"Sending {job['type']} to {job['to']}…"))
        try:
            SENDERS[job["type"]](job, self.settings)
            time.sleep(3)
            status = "sent"
            if job.get("screenshot"):
                status += " (screenshot saved)"
                log("Screenshot: " + screenshot(job["type"].replace(" ", "_")))
            log(f"SENT {job['type']} to {job['to']}")
        except Exception as e:
            status = f"failed: {e}"[:150]
            log(f"FAILED {job['type']} to {job['to']}: {e}")
            try:
                log("Screenshot: " + screenshot("failed"))
            except Exception:
                pass
        job["status"] = status
        self.set_status(f"{job['type']} to {job['to']}: {status}")
        return status

    def worker(self):
        last_nudge = 0.0
        while True:
            now = dt.datetime.now()
            with self.lock:
                waiting = [j for j in self.queue if j["status"] == "waiting"]
                due = [j for j in waiting if dt.datetime.strptime(j["when"], TIME_FMT) <= now]
            want_awake = bool(waiting) and self.awake_var.get()
            if want_awake != self.awake:
                keep_awake(want_awake)
                self.awake = want_awake
                log("Keep-awake ON" if want_awake else "Keep-awake OFF")
            if want_awake and time.time() - last_nudge > 60:
                nudge_input()
                last_nudge = time.time()

            for job in due:
                self.run_job(job)
                with self.lock:
                    save_json(QUEUE_FILE, self.queue)
                self.after(0, self.refresh)

            if due:
                with self.lock:
                    all_done = not any(j["status"] == "waiting" for j in self.queue)
                if all_done:
                    self.finish()
            time.sleep(10)

    def finish(self):
        action = self.after_var.get()
        if action == "Do nothing":
            return
        keep_awake(False)
        self.awake = False
        log(f"All messages done; {action.lower()} in 60 seconds")
        time.sleep(60)
        if action == "Shut down":
            subprocess.run(["shutdown", "/s", "/t", "0"])
        elif action == "Sleep":
            subprocess.run(["rundll32.exe", "powrprof.dll,SetSuspendState", "0,1,0"])

    def on_close(self):
        if any(j["status"] == "waiting" for j in self.queue):
            if not messagebox.askyesno(
                    "Messages waiting",
                    "Messages are still scheduled. If you close this window they won't send.\nClose anyway?"):
                return
        keep_awake(False)
        self.destroy()


if __name__ == "__main__":
    App().mainloop()
