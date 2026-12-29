import AVFoundation
import CoreAudio
import SwiftUI

struct AudioPage: View {
    @ObservedObject var app: AppController
    @State private var devices = Microphone.available()

    private var inputMissing: Bool {
        !app.microphoneUID.isEmpty && !devices.contains { $0.id == app.microphoneUID }
    }

    private var microphoneDetail: String {
        if inputMissing { return "Reconnect this input or choose another." }
        let mic = app.microphoneUID.isEmpty ? AVCaptureDevice.default(for: .audio)
                                           : AVCaptureDevice(uniqueID: app.microphoneUID)
        if let type = mic?.transportType,
           type == kAudioDeviceTransportTypeBluetooth || type == kAudioDeviceTransportTypeBluetoothLE {
            return "Bluetooth mics can take a moment to start. For less delay, try a built-in or wired mic."
        }
        return "Applies only to Voxa."
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(spacing: 0) {
                    SettingRow("Microphone", detail: microphoneDetail) {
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
                        permission("Accessibility", detail: "Insert text in other apps. Web pages, Electron apps and some other fields use a brief clipboard paste on this Mac.",
                                   allowed: app.accessibility, action: app.requestAccessibility)
                        if app.accessibility && app.bound {
                            Divider()
                            SettingRow("Test paste", detail: app.testNextHold
                                       ? "Start within one minute. Click in a blank field before you finish."
                                       : "Insert “Voxa test” once with your microphone off.") {
                                Button(app.testNextHold ? "Cancel Test" : "Test Paste", action: app.toggleTest)
                                    .disabled(app.busy)
                            }
                        }
                    }.flowGroup()
                }
                SettingRow("Quick copy for one minute",
                           detail: "Copy original or cleaned text from the menu. These temporary copies clear on lock or quit. Manage the 7-day log in History.") {
                    Toggle("Quick copy", isOn: $app.settings.recoverLast).flowSwitch()
                }.flowGroup()
                Text("Audio stays on this Mac. Voxa saves preferences, dictionary entries and snippets. History and My Voice are encrypted separately. No recordings are saved.")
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
