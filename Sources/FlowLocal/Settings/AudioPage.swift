import AVFoundation
import SwiftUI

struct AudioPage: View {
    @ObservedObject var app: AppController
    @State private var devices = Microphone.available()

    private var inputMissing: Bool {
        !app.microphoneUID.isEmpty && !devices.contains { $0.id == app.microphoneUID }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(spacing: 0) {
                    SettingRow("Microphone", detail: inputMissing ? "Reconnect this input or choose another." :
                                "Applies only to Flow Local.") {
                        Picker("Microphone", selection: $app.microphoneUID) {
                            Text("System default").tag("")
                            if inputMissing { Text("Disconnected").tag(app.microphoneUID) }
                            ForEach(devices) { device in Text(device.name).tag(device.id) }
                        }.labelsHidden().frame(width: 240).disabled(app.busy)
                    }
                    Divider()
                    SettingRow("Speech model", detail: modelDetail) {
                        if ParakeetService.bundledModel != nil {
                            Picker("Speech model", selection: Binding(get: { app.preferParakeet },
                                                                      set: app.selectParakeet)) {
                                Text("Parakeet v2").tag(true)
                                Text("Apple Speech").tag(false)
                            }.labelsHidden().frame(width: 160).disabled(app.probing || app.busy)
                        } else { Text("Apple Speech").foregroundStyle(.secondary) }
                    }
                    if app.modelIssue != nil || app.engine == nil && !app.probing {
                        HStack {
                            Text(app.modelIssue ?? "No English model available.").foregroundStyle(.orange)
                            Spacer()
                            Button("Retry", action: app.checkEngine).disabled(app.probing || app.busy)
                        }.padding(.bottom, 12)
                    }
                }.flowGroup()
                SettingRow("Recheck fast speech", detail: "Parakeet listens again at slower speeds when speech is fast or unclear. Pasting may take a moment longer.") {
                    Toggle("Recheck fast speech", isOn: $app.settings.reviewsSpeech).flowSwitch()
                        .disabled(!app.preferParakeet)
                }.flowGroup()
                VStack(alignment: .leading, spacing: 8) {
                    Text("Permissions").font(.headline)
                    VStack(spacing: 0) {
                        permission("Microphone", detail: "Used during dictation and voice setup.",
                                   allowed: app.mic == .authorized,
                                   request: app.mic == .notDetermined, action: app.requestMic)
                        if app.engine == .legacy {
                            Divider()
                            permission("Speech recognition", detail: "Needed for Apple’s fallback recognizer.",
                                       allowed: app.speech == .authorized,
                                       request: app.speech == .notDetermined, action: app.requestSpeech)
                        }
                        Divider()
                        permission("Accessibility", detail: "Paste directly in other apps. Codex uses a temporary local clipboard paste.",
                                   allowed: app.accessibility, action: app.requestAccessibility)
                        if app.accessibility && app.bound {
                            Divider()
                            SettingRow("Test paste", detail: app.testNextHold
                                       ? "Focus a blank field and use your shortcut within one minute."
                                       : "Insert “Flow Local test” once with your microphone off.") {
                                Button(app.testNextHold ? "Cancel Test" : "Test Paste", action: app.toggleTest)
                                    .disabled(app.busy)
                            }
                        }
                    }.flowGroup()
                }
                SettingRow("Keep last dictation for one minute",
                           detail: "Copy the original or cleaned text from the menu. Memory only, cleared on lock or quit. Failed takes stay available for manual copy.") {
                    Toggle("Keep last dictation", isOn: $app.settings.recoverLast).flowSwitch()
                }.flowGroup()
                Text("Audio is processed on this Mac. Flow Local saves preferences, dictionary entries, snippets and an optional encrypted voice profile. It has no recording library or cloud account.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.padding(.horizontal, 1)
        }
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasConnectedNotification)) { _ in
            devices = Microphone.available()
        }
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasDisconnectedNotification)) { _ in
            devices = Microphone.available()
        }
    }

    private var modelDetail: String {
        if app.probing && app.preferParakeet {
            return app.ready ? "Preparing Parakeet. Apple speech is ready." : "Preparing Parakeet…"
        }
        return app.engine == .parakeet ? "English · NVIDIA Parakeet TDT 0.6B" : "English (Canada) · On device"
    }

    private func permission(_ title: String, detail: String, allowed: Bool,
                            request: Bool = false, action: @escaping () -> Void) -> some View {
        SettingRow(title, detail: detail) {
            if allowed {
                Label("Allowed", systemImage: "checkmark.circle.fill").font(.callout)
                    .foregroundStyle(Color.flowAccent)
            } else {
                Button(request ? "Allow" : "Open Settings", action: action)
            }
        }
    }
}
