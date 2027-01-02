# The Mac App Store edition

AFM Studio comes in two editions, built from the same code.

| | GitHub (free) | Mac App Store (planned) |
| --- | --- | --- |
| Chat, images, recipes, structured output, batch, compare, history | Yes | Yes |
| Sell an Item | Yes | Yes |
| Local OpenAI-compatible API | Yes | Yes |
| `afm` command and MCP server | Yes | No |
| Read file and List folder tools | Yes | No |
| Updates | Checks GitHub if you turn it on | App Store |
| Sandboxed | No | Yes |
| Bundle ID | `dev.ry-ops.afm-studio` | `dev.ry-ops.afm-studio.appstore` |

The App Store requires the sandbox, which lets an app read only files the person picks. In tests, `afm -f`, `afm -i` and the MCP `path` option couldn't read files there. The App Store also forbids other ways to update.

The editions keep separate data. Chats don't move from one to the other.

## Build it

```bash
bash scripts/build-appstore.sh              # build/appstore/AFM Studio.app, signed for testing on this Mac
bash scripts/build-appstore.sh --package    # also the signed installer package, in build/appstore/package
bash scripts/build-appstore.sh --validate   # also Apple's validation; nothing is submitted
```

`--package` and `--validate` need Xcode signed in to the developer account. Xcode creates the store certificates and profile.

The script sets `AFM_APP_STORE=1`, which defines `APP_STORE` for every target. Use `Edition.isAppStore` for text and options, and `#if !APP_STORE` for code that must not ship in the store.

## Before the first submission

- [ ] Finish the App Store Connect account setup
- [x] Register the bundle ID and create the app record
- [x] Create the distribution certificates and the store provisioning profile
- [x] Add packaging to the script and validate with Apple's tools
- [x] Choose the first store version number: 1.0.0, for both editions
- [ ] Upload a build
- [x] Take store screenshots, in [app-store](app-store)
- [x] Test the file and folder pickers, batch, exports, pictures, Fetch web page and the local API in the sandbox
- [ ] Test drag and drop and Paste Image by hand in the sandbox
- [ ] Review the [listing draft](app-store/listing.md)
- [ ] Fill in the store listing, the privacy answers and the [privacy policy](../PRIVACY.md) link, then submit
