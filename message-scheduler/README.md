# Send Later for Outlook (Windows)

Finds every email waiting to be sent in classic Outlook and schedules it, like iMessage "Send Later".

## What it scans (all Outlook accounts, on open and when you press R)
- **Scheduled**: Outbox emails with a send time, with a live countdown
- **Tagged Send Later**: drafts with the "Send Later" category or a follow-up flag
- **Outbox**: emails stuck in the Outbox with no send time
- **Drafts**: everything else you've written but not sent

## Using it
- Arrow keys move between cards, Enter opens the card, R rescans, A changes what happens after sending, T switches light and dark mode (starts from your Windows setting)
- Mouse works too: click to select, double-click to open
- Enter on a draft opens the Send Later picker (In 1 hour, Tonight, Tomorrow morning, Monday morning, or any date and time)
- Enter on a scheduled email: change time, move back to Drafts, or send now

Outlook holds scheduled emails in the Outbox until their time. Keep Outlook and this app open and the PC logged in; the app keeps the PC awake and unlocked until everything has sent.
The new Outlook app isn't supported (no automation); use classic Outlook.

## Updates
Every copy checks GitHub Releases on start and every 6 hours and updates itself. Latest: https://github.com/Jamstand/just-be-making-stuff/releases
