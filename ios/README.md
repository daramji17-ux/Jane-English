# Jane English — native iOS

SwiftUI application for iPhone and iPad (iOS/iPadOS 17 or later). Existing website remains unchanged.

## Open and run
Open `JaneEnglish.xcodeproj` in Xcode, select the JaneEnglish scheme and an iOS Simulator. For a device or App Store distribution, select your Apple Developer team in Signing & Capabilities and confirm the provisional bundle identifier `com.martinstudio.janeenglish`. No external packages, login, server or network required.

## Features
- 12 illustrated bilingual fables bundled offline, independent cover and story illustrations
- Dark by default; light and system options
- Adjustable English and Korean font size, persistent settings
- Samantha (US English) preferred by default; falls back to the device's US English voice when unavailable
- Individual listening, repeat twice, whole story, stop, configurable speed/repetitions/interval
- Full, beginner, intermediate and advanced display modes
- Automatic highlight and scrolling during reading

The five stories after The Bundle of Sticks were replaced or rewritten in narrative present tense. The earlier story texts are retained except for the lizard's cricket to match its illustration. The two artwork sheets are cropped in memory into their twelve equal cells.

## Validation
GitHub Actions compiles an unsigned Simulator build. Test voice availability, audio, visual layouts and accessibility on actual iPhone/iPad before release. App Store signing and distribution are not configured.
