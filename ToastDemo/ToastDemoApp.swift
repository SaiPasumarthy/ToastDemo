// xcode: set sdk=iOS

//
//  ToastDemoApp.swift
//  Demo for DynamicIslandToast.swift
//

import SwiftUI

@main
struct ToastDemoApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .dynamicIslandToasts()   // <- install once
        }
    }
}

struct ContentView: View {

    @State private var showSheet = false

    var body: some View {
        NavigationStack {
            List {
                Section("Toasts") {
                    Button("Success") {
                        ToastCenter.shared.show(
                            icon: "checkmark.circle.fill",
                            title: "Saved Saved Saved Saved",
                            message: "Your changes are synced",
                            tint: .green
                        )
                    }
                    Button("Error") {
                        ToastCenter.shared.show(
                            icon: "exclamationmark.triangle.fill",
                            title: "Upload failed",
                            message: "Tap to retry",
                            tint: .red
                        )
                    }
                    Button("Single line") {
                        ToastCenter.shared.show(
                            icon: "bolt.fill",
                            title: "Charging",
                            tint: .yellow
                        )
                    }
                    Button("Queue three") {
                        let c = ToastCenter.shared
                        c.show(icon: "1.circle.fill", title: "First", tint: .blue, duration: 1.6)
                        c.show(icon: "2.circle.fill", title: "Second", tint: .purple, duration: 1.6)
                        c.show(icon: "3.circle.fill", title: "Third", tint: .pink, duration: 1.6)
                    }
                }

                Section("Over other layers") {
                    Button("Present sheet, then toast") {
                        showSheet = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                            ToastCenter.shared.show(
                                icon: "square.stack.3d.up.fill",
                                title: "Above the sheet",
                                message: "Rendered in its own window",
                                tint: .teal
                            )
                        }
                    }
                }
            }
            .navigationTitle("Island Toasts")
        }
        .sheet(isPresented: $showSheet) {
            Text("A sheet")
                .font(.title2)
                .presentationDetents([.medium])
        }
    }
}

#Preview {
    ContentView().dynamicIslandToasts()
}
