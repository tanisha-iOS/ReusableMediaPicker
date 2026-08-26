//
//  ExampleApp.swift
//  MediaPickerExample
//
//  Entry point for the example app. This app depends on MediaPicker as a Swift Package
//  (see ../project.yml's `packages:` section) — nothing in this folder is the SDK itself.
//

import SwiftUI

@main
struct ExampleApp: App {
    var body: some Scene {
        WindowGroup {
            DemoContentView()
        }
    }
}
