fastlane documentation
----

# Installation

Make sure you have the latest version of the Xcode command line tools installed:

```sh
xcode-select --install
```

For _fastlane_ installation instructions, see [Installing _fastlane_](https://docs.fastlane.tools/#installing-fastlane)

# Available Actions

## iOS

### ios screenshots

```sh
[bundle exec] fastlane ios screenshots
```

Capture simulator screenshots and generate App Store promotional images

### ios doctor

```sh
[bundle exec] fastlane ios doctor
```

Check fastlane release configuration without contacting App Store Connect

### ios metadata

```sh
[bundle exec] fastlane ios metadata
```

Upload App Store metadata and screenshots only

### ios app_record

```sh
[bundle exec] fastlane ios app_record
```

Create or verify the App Store Connect app record

### ios universal_record

```sh
[bundle exec] fastlane ios universal_record
```

Verify the same App Store app record has the macOS platform version

### ios pricing

```sh
[bundle exec] fastlane ios pricing
```

Ensure the App Store app has free pricing configured

### ios privacy

```sh
[bundle exec] fastlane ios privacy
```

Publish App Store app privacy details

### ios upload

```sh
[bundle exec] fastlane ios upload
```

Upload a locally archived IPA to App Store Connect without submitting for review

### ios submit_review

```sh
[bundle exec] fastlane ios submit_review
```

Submit an uploaded build, or upload an IPA and submit it, for App Review

----


## Mac

### mac metadata

```sh
[bundle exec] fastlane mac metadata
```

Upload macOS App Store metadata and screenshots only

### mac upload

```sh
[bundle exec] fastlane mac upload
```

Upload a locally packaged macOS PKG to App Store Connect without submitting for review

### mac submit_review

```sh
[bundle exec] fastlane mac submit_review
```

Submit an uploaded macOS build, or upload a PKG and submit it, for App Review

----

This README.md is auto-generated and will be re-generated every time [_fastlane_](https://fastlane.tools) is run.

More information about _fastlane_ can be found on [fastlane.tools](https://fastlane.tools).

The documentation of _fastlane_ can be found on [docs.fastlane.tools](https://docs.fastlane.tools).
