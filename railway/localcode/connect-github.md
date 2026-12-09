---
description: "Connect GitHub so Local Code can clone, commit and push"
---
Connect this server to the user's GitHub account.

1. Run `lc-github status`. If it says connected, tell the user which account and stop.
2. Otherwise run `lc-github login` once. Show the user the code in bold and the link https://github.com/login/device, and tell them: open the link, enter the code, press Authorize, then reply "done".
3. End your turn there. Do not wait in the same turn and do not run login again.
4. When the user replies, run `lc-github status`; if not connected yet, run `lc-github wait` once (up to 2 minutes). Running `lc-github login` again shows the same code while it is still valid.
5. When connected, say they can now ask things like "clone my repo X", "commit and push", or "open a pull request".
