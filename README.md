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

Settings such as your Goodreads user ID, Libby library code and Claude API key are entered in the app's Sync tab and stored on the device (the API key in the Keychain).
