# Munim for iPhone

A native app for the newest iOS. It reads from a Munim you run: the same server and the same API as the web app. It keeps nothing of its own but the sign-in and how you want it to look.

Built so far: signing in, the Stream, an item with its discussion, Search, Read later and Saved, and Appearance. `PROGRESS.md` at the root lists what is still to come.

## Building it

You need a Mac with the current Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

1. Copy `Signing.xcconfig.example` to `Signing.xcconfig` and fill in your Apple developer Team ID and a bundle identifier of your own. That file is not committed.
2. `xcodegen generate`, then open `Munim.xcodeproj`. The first build asks you to trust the OpenAPI generator plug-in, which writes the API client.
3. Choose your iPhone and press Run. Xcode makes the certificate and profile itself (automatic signing), provided your Apple ID is added under Xcode's Settings, Accounts. The iPhone needs Developer Mode switched on (Settings, Privacy and Security).

`./build.sh` builds from the command line for the simulator; `./build.sh test` runs the tests.

## Tests

- `MunimTests`: the logic, with nothing running.
- `MunimUITests`: the whole app against a real server, in parts (sign-in, the Stream, an article, books, reading aloud, Settings and so on). Start the disposable server, then run them; the script puts the server's data back to `seed.py` first:

  ```sh
  pnpm db && pnpm test-stack:server        # in one terminal, from the repository root
  MUNIM_SIMULATOR="platform=iOS Simulator,name=iPhone 18 Pro" apps/ios/build.sh test
  ```

  To try one screen, name its part, or several: `apps/ios/build.sh test Stream Article`. `Unit` names the unit tests. A part alone takes about two minutes; all of them over twenty.

  Set `TEST_RUNNER_MUNIM_SHOTS` to a folder to keep a picture of each screen.

## How it is put together

- **Save to Munim.** An action in other apps' share sheets (`MunimShare`), listed under the row of apps, puts the link shared into Read later. Open the app and sign in once first: the extension uses the sign-in the app leaves for it in the keychain. Its bundle identifier is yours with `.share` added, which Xcode registers when it signs.

- `project.yml` is the project; `Munim.xcodeproj` is generated from it.
- `Munim/Api/openapi.json` is written by `pnpm gen:api` from the server's document (`openapi.py` says why it is not the same file). The Swift client and types are generated from it at build time: nothing about the API is written by hand.
- `Munim/Design/Theme.swift` holds every colour, as the same OKLCH values the web app's token block has.
- **Reading aloud** happens on the device (`Munim/Voice`): [Kokoro](https://huggingface.co/hexgrad/Kokoro-82M) (Apache 2.0), which the app fetches once from Hugging Face when asked to, and [espeak-ng](https://github.com/espeak-ng/espeak-ng) (GPL 3 or later) for how words are pronounced.
- IBM Plex is bundled under the SIL Open Font License (`Munim/Resources/Fonts/OFL.txt`).
