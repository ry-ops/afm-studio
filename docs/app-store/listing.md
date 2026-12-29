# Store listing draft

Not submitted yet. Apple's limits are in brackets.

| Field | Text |
| --- | --- |
| Name [30] | AFM Studio |
| Subtitle [30] | Private AI, right on your Mac |
| Promotional text [170] | Chat, summarize, rewrite and pull data out of text and pictures with the model built into your Mac. No account, no subscription, no tracking. |
| Keywords [100] | `offline,llm,chat,summarize,rewrite,proofread,translate,json,batch,ocr,prompt,writing,local,developer` |
| Primary category | Developer Tools |
| Secondary category | Productivity |
| Support URL | https://github.com/ry-ops/afm-studio/issues |
| Marketing URL | https://ry-ops.github.io/afm-studio/ |
| Privacy policy URL | https://github.com/ry-ops/afm-studio/blob/main/PRIVACY.md |
| Copyright | 2026 ry-ops |
| App privacy answer | Data Not Collected |

## Description [4000]

AFM Studio is a private AI workbench for your Mac. It runs Apple's on-device foundation model, so your prompts, files and pictures are processed on your Mac. There's no account, no subscription and no tracking, and the model works offline.

CHAT
Ask questions, draft text and think out loud. Add up to four pictures to a message and ask about them. Optional tools give the model a calculator, the date and, if you turn it on, web pages.

RECIPES
Summarize, rewrite, proofread, translate, redact, draft an email reply, or pull action items out of your notes. Long documents are split up and combined for you. You can also write your own recipes.

BATCH
Pick a folder and run one recipe over every text file in it. Export the results as CSV, JSON Lines or Markdown.

STRUCTURED OUTPUT
Describe the fields you want and get valid JSON back, ready for a spreadsheet or a script.

FOR DEVELOPERS
Turn on a local API that works with tools made for the OpenAI Chat Completions API. It only accepts connections from your own Mac. Compare settings side by side, count tokens and measure speed.

GOOD TO KNOW
The on-device model is small. It's good at working with text you give it, and weaker at general knowledge, math and code. Check important details, especially numbers read from pictures.

REQUIREMENTS
macOS 27 or later, on a Mac with Apple silicon that supports Apple Intelligence, with Apple Intelligence turned on.

## Notes for App Review

AFM Studio needs Apple Intelligence turned on (System Settings > Apple Intelligence & Siri). Without it, the app explains what to do and offers a button to open System Settings. There's no account or sign-in.

NETWORK SERVER ENTITLEMENT (com.apple.security.network.server)
This is needed for the local API, a user-facing feature. When the user turns it on, the app runs an HTTP server (using NWListener from Network.framework) that accepts incoming connections from other apps on the same Mac, such as editors and scripts, so they can use Apple's on-device model. Without the entitlement, the sandbox blocks this feature.

The server is off by default, so it isn't visible until it's turned on. It listens only on 127.0.0.1 and can't be reached from other devices.

To see it working:
1. Open AFM Studio and choose Go > API (Command-9).
2. Turn on "Run server". The address http://127.0.0.1:11535/v1 appears next to the switch.
3. In Terminal, run: curl http://127.0.0.1:11535/health
4. The app returns a JSON response. This step works even if Apple Intelligence is off.
5. To get a response from the model, with Apple Intelligence on, copy the curl example shown in the API pane and run it in Terminal.

NETWORK CLIENT ENTITLEMENT (com.apple.security.network.client)
This is for the optional Fetch web page tool in chat, which is also off by default.

"AFM Studio" is an independent app and isn't made by Apple.

## App Sandbox Information

Usage information for `com.apple.security.network.server`:

Used by the local API. When the user turns on "Run server" in the API pane (Go > API), the app listens for incoming HTTP connections on 127.0.0.1, port 11535 by default, so other apps on the same Mac can use Apple's on-device model. Off by default. Not reachable from other devices. To test: turn on "Run server", then run in Terminal: curl http://127.0.0.1:11535/health
