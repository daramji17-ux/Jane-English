# Jane English iOS release

The existing web app remains on main. Native code lives on ios. This repository has a manually triggered TestFlight upload workflow on main, which checks out ios.

## One-time Apple setup
1. Register an explicit iOS App ID: `com.martinstudio.janeenglish`.
2. Create an App Store Connect app record, primary language Korean or English, iOS platform. Suggested SKU: `jane-english-ios`.
3. Add Actions repository variable `APPLE_TEAM_ID` and secrets `ASC_KEY_ID`, `ASC_ISSUER_ID`, and `ASC_PRIVATE_KEY`. Use an authorized App Store Connect team API key; never put the private key in source control or chat.
4. Manually run **Publish Jane English to TestFlight** from main. Leave internal_only unchecked to upload a build also eligible for App Store review.
5. After Apple processing, assign a TestFlight group and install on a real iPhone.
6. Provide Store metadata, app privacy answers and screenshots; submit for review only after on-device testing.

Privacy: https://daramji17-ux.github.io/Jane-English/privacy.html
Support: https://daramji17-ux.github.io/Jane-English/support.html

The native app collects no data; settings are stored locally. Validate official account disclosures, content rating, and actual app behavior before submitting. The screenshots workflow on ios captures real device-simulator views.
