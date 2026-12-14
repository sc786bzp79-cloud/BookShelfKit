# BookShelfKit

A personal reading app for iPhone and iPad: one place for books across Goodreads, Audible and Libby, with covers, details, library availability and Claude-powered suggestions.

This package holds the app's code. The app project (built in Swift Playgrounds) adds it as a Swift package and supplies its own starter data, so no personal information lives here.

## Use

```swift
import SwiftUI
import BookShelfKit

@main
struct MyApp: App {
    init() { BookShelf.configure() }
    var body: some Scene {
        WindowGroup { BookShelfRootView(starter: StarterLibrary()) }
    }
}
```

Accounts are connected inside the app's Accounts tab: Audible (sign in on Amazon's page), Libby (8-digit setup code), Goodreads (profile link, plus optional CSV import) and a Claude API key. Sign-ins and keys are stored in the device Keychain; nothing personal is stored in this repository.
