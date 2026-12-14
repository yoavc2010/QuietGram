# QuietGram for iPhone

QuietGram is an experimental SwiftUI and WebKit client for creators who want to check Instagram messages, prepare stories and open individual reels without getting pulled into continuous playback. It limits navigation inside this app only. It cannot change the behavior of the official Instagram app.

This source edition is based on version 5.3. It runs on iOS 16 or later and uses Apple frameworks. It is independent of Instagram and Meta.

## Build on a Mac

Use Xcode with an iOS SDK and the command line tools. From the repository root, run the following commands.

~~~sh
make check
make build
~~~

The first command runs offline checks for URL routing, navigation, account isolation, report calculations, story behavior and live drafts. The second compiles an unsigned iOS app with a placeholder profile. To inspect that project in Xcode, run `make project` and open `QuietGram.xcodeproj`. This regenerates the project file from `project.pbxproj`.

## Use your own profile

1. Run `python3 configure.py` in Terminal. Enter only your Instagram username. The script generates a separate project under `.build/` and prints its location.
2. Open the printed project in Xcode. In **Signing & Capabilities**, select your own team and a unique bundle identifier.
3. Select an iPhone and run the app. Use Instagram's sign-in page. Never paste a password or access token into source files.

Each configuration creates a new local copy. Make code changes in the repository and regenerate the copy to include them. Keep the generated folder private.

## Scope and data

- `Route.swift` handles links and account boundaries. `Guard.js` adjusts navigation in the embedded web view. Instagram changes can break these behaviors. Test changes with a non-sensitive account.
- The source distribution omits personal analytics, media, signing settings, the private companion app, its pairing scripts and custom artwork. Features that require an imported creator index or a paired Meta account are unavailable without separate setup.
- Connected publishing uses external services. Trial sharing uploads video to **tmpfiles.org** for a temporary public URL that anyone with the link can open. Avoid sensitive videos. Regular publishing uses Meta services.
- Only share synthetic fixtures in issues or pull requests. Remove cookies, identifiers, private messages and media from logs and screenshots.

## Contributing

Include steps to reproduce the issue, expected behavior and iOS version. For navigation changes, add a fixture or a regression check and run `make check` before opening a pull request.
