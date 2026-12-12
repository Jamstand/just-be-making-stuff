# Message Scheduler (Windows)

Schedule Teams chat messages, Teams channel posts and Outlook emails to send while you're away.

## Get the exe
GitHub → Actions → "Build Message Scheduler exe" → latest run → download **MessageScheduler** artifact → unzip → run `MessageScheduler.exe`.

## Before you leave
1. Open Teams (and Outlook, for email) and stay signed in.
2. Add your messages, then click **Send now (test)** once with a message to yourself.
3. If the test doesn't send, use **Settings → Record mouse positions** (Chat box / Chat Send, or Channel 'Start a post' / Channel Send) and test again.
4. Leave the app open and the PC logged in. Don't lock it (Win+L) — clicks can't reach a locked screen.
5. Pick what happens after everything is sent: do nothing, sleep, or shut down.

Logs and screenshots: `%APPDATA%\MessageScheduler`.
Channel posts need the channel link (… next to channel → Get link to channel) and a recorded "Start a post" position.
