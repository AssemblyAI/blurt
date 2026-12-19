// swift-tools-version:6.2
import PackageDescription

// The apps' remote packages, restated so they have a lockfile. Nothing builds
// this package: both apps are generated from their project.yml, so the
// Package.resolved Xcode writes sits inside a project that is not committed.
// The one beside this file is, and it records the commit each version tag
// pointed at when the pin was reviewed. scripts/check-package-pins.sh fails
// when a project.yml, this manifest and that file disagree on a version, and
// --seed writes that app's subset into its generated project before Xcode
// resolves packages with automatic resolution disabled.
// Dependabot reads the pair (.github/dependabot.yml).
//
// To move a package: change `exactVersion:` in its project.yml and `exact:`
// here, then run `swift package resolve` in this directory (macOS or Linux) and
// commit the Package.resolved it rewrites. A Dependabot pull request changes
// only this directory, so it stays red until project.yml is moved to match.
let package = Package(
  name: "BlurtAppPins",
  dependencies: [
    // App/Blurt/project.yml
    .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1"),
    // App/BlurtiOS/project.yml
    .package(url: "https://github.com/KeyboardKit/KeyboardKit.git", exact: "11.3.2"),
    .package(url: "https://github.com/LicenseKit/LicenseKit.git", exact: "2.4.1"),
  ]
)
