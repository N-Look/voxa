import Accelerate
import AVFoundation
import XCTest
@testable import FlowLocal

final class VoiceTests: XCTestCase {
    static var models: URL {
        URL(filePath: ProcessInfo.processInfo.environment["FLOW_VOICE_MODEL_DIR"] ?? ".build/Models/MyVoice")
    }

    private func folder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    private func requireModels() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FLOW_VOICE_TEST"] == "1")
    }

    func testVoiceProfileStaysEncryptedLocalAndCanBeForgotten() throws {
        let root = try folder()
        let keys = TemporaryKey()
        let vault = VoiceVault(directory: root.appending(path: "voice"), keys: keys)
        let profile = VoiceProfile(
            reference: VoiceReference(magnitude: [Float](repeating: 0.1234, count: 257 * 376),
                                      context: [Float](repeating: 0.876, count: 512 * 298)),
            signature: [1] + [Float](repeating: 0, count: 191)
        )
        XCTAssertFalse(vault.exists)
        XCTAssertThrowsError(try vault.read())
        try vault.save(profile)
        let first = try Data(contentsOf: vault.file)
        XCTAssertNil(first.range(of: profile.reference.context.prefix(20).withUnsafeBytes { Data($0) }))
        let attributes = try FileManager.default.attributesOfItem(atPath: vault.file.path)
        XCTAssertEqual(attributes[.posixPermissions] as? Int, 0o600)
        XCTAssertEqual(try vault.read().signature, profile.signature)
        XCTAssertEqual(try vault.read().reference.context, profile.reference.context)
        XCTAssertThrowsError(try VoiceVault(directory: vault.directory, keys: TemporaryKey()).read())
        try vault.save(profile)
        var changed = try Data(contentsOf: vault.file)
        XCTAssertNotEqual(first, changed)
        changed[changed.startIndex + 100] ^= 1
        try changed.write(to: vault.file)
        XCTAssertThrowsError(try vault.read())
        try vault.forget()
        XCTAssertFalse(vault.exists)
        XCTAssertNoThrow(try vault.forget())
    }

    @MainActor
    func testMissingProfileOrModelsNeverSilentlyDisablesFiltering() async throws {
        let name = "VoiceTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(true, forKey: "myVoice.enabled")
        let service = VoiceService(directory: nil, vault: VoiceVault(directory: try folder(), keys: TemporaryKey()))
        let controller = VoiceSetup(defaults: defaults, service: service, available: false, configured: false)
        XCTAssertFalse(controller.ready)
        controller.restoreIfNeeded()
        let deadline = ContinuousClock.now + .seconds(2)
        while controller.busy && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertTrue(controller.enabled)
        XCTAssertNil(controller.profile)
        XCTAssertNotNil(controller.issue)
        XCTAssertFalse(controller.ready)
        controller.setEnabled(false)
        XCTAssertTrue(controller.ready)
        XCTAssertFalse(defaults.bool(forKey: "myVoice.enabled"))
    }

    func testRejectsSilenceClippingInvalidBuffersAndBriefEnrollment() throws {
        for audio in [[Float](), [Float](repeating: 0, count: 128_000),
                      [Float](repeating: 1, count: 128_000), [Float](repeating: 0.2, count: 128_000),
                      [Float](repeating: .nan, count: 128_000), [Float](repeating: 0, count: 80_000)
                        + [Float](repeating: 0.08, count: 20_000)] {
            XCTAssertThrowsError(try VoiceModels.enrollmentSample(audio))
        }
        XCTAssertThrowsError(try VoiceProfile(reference: .init(magnitude: [], context: []), signature: []).validate())
    }

    func testSpeakerIsolationPreservesDurationAcrossBufferSizesAndRelease() throws {
        try requireModels()
        let root = try folder()
        let models = try VoiceModels(directory: Self.models)
        let example = try samples(synthesize(root, "profile", "Samantha", Self.sample))
        let profile = try models.enroll(Array(example.prefix(128_000)))
        let source = try samples(synthesize(root, "take", "Samantha", Self.request))
        let full = try VoiceFilter(models: models, profile: profile)
        let expected = try full.push(source, final: true)
        XCTAssertTrue(full.matched)
        XCTAssertEqual(expected.count, source.count)
        XCTAssertTrue(expected.allSatisfy(\.isFinite))
        XCTAssertThrowsError(try full.push([]))
        for step in [257, 8_192] {
            let filter = try VoiceFilter(models: models, profile: profile)
            var observed = [Float]()
            for start in stride(from: 0, to: source.count, by: step) {
                observed += try filter.push(Array(source[start..<min(start + step, source.count)]))
            }
            observed += try filter.push([], final: true)
            XCTAssertEqual(observed.count, source.count)
            XCTAssertTrue(filter.matched)
            XCTAssertLessThan(zip(observed, expected).lazy.map { abs($0 - $1) }.max() ?? 0, 0.0001)
        }
        let silent = try VoiceFilter(models: models, profile: profile)
        let quiet = try silent.push([Float](repeating: 0, count: 36_513), final: true)
        XCTAssertFalse(silent.matched)
        XCTAssertTrue(quiet.allSatisfy { $0 == 0 })
    }

    @MainActor
    func testVoiceChangeAcrossPauseNeedsANewMatch() async throws {
        try requireModels()
        let root = try folder()
        let models = try VoiceModels(directory: Self.models)
        let enrollment = try samples(synthesize(root, "example", "Samantha", Self.sample))
        let profile = try models.enroll(Array(enrollment.prefix(128_000)))
        let own = try samples(synthesize(root, "target", "Samantha", "Send the report tomorrow morning."))
        let other = try samples(synthesize(root, "other", "Daniel", "The purple giraffe is riding a bicycle."))
        for pause in [8_320, 16_900] {
            let input = own + [Float](repeating: 0, count: pause) + other
            let filter = try VoiceFilter(models: models, profile: profile)
            var result: [Float] = []
            for i in stride(from: 0, to: input.count, by: 1_024) {
                result += try filter.push(Array(input[i..<min(i + 1_024, input.count)]))
            }
            result += try filter.push([], final: true)
            XCTAssertTrue(filter.matched)
            XCTAssertEqual(result.count, input.count)
            XCTAssertGreaterThan(vDSP.sumOfSquares(result.prefix(own.count)), 0.1)
            XCTAssertLessThan(vDSP.sumOfSquares(result.suffix(other.count)), 0.0001)
            let single = try VoiceFilter(models: models, profile: profile)
            let all = try single.push(input, final: true)
            XCTAssertLessThan(zip(all, result).lazy.map { abs($0 - $1) }.max() ?? 0, 0.0001)
        }
    }

    @MainActor
    func testFilteredPreviewAndReleaseInRealTime() async throws {
        try requireModels()
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FLOW_LATENCY_TEST"] == "1")
        let root = try folder()
        let service = VoiceService(directory: Self.models, vault: VoiceVault(directory: root, keys: TemporaryKey()))
        let enrollment = try samples(synthesize(root, "example", "Samantha", Self.sample))
        let profile = try await service.enroll(Array(enrollment.prefix(128_000)))
        let target = try synthesize(root, "request", "Samantha", Self.request, rate: 48_000)
        let background = try synthesize(root, "other", "Daniel",
            "The purple giraffe ate yellow bananas near the ocean while the train was passing by.", rate: 48_000)
        let combined = try blend(target, background, in: root)
        try await ParakeetService.shared.prepare(at: ParakeetTests.directory)
        let start = ContinuousClock.now
        var release = start
        var first: Duration?
        var previews = 0
        let final = try await LocalSpeech.transcribeFixture(combined, engine: .parakeet, review: true,
            voice: profile, voiceService: service, onRelease: { release = .now }) { text in
                first = first ?? start.duration(to: .now)
                previews += 1
                XCTAssertTrue(Set(RecognitionBenchmark.words(text))
                    .isDisjoint(with: ["purple", "giraffe", "bananas", "ocean", "train"]))
            }
        let latency = release.duration(to: .now)
        let initial = try XCTUnwrap(first)
        let errors = RecognitionBenchmark.distance(RecognitionBenchmark.words(Self.request),
                                                    RecognitionBenchmark.words(final))
        print("VOICE live preview=\(initial) updates=\(previews) release=\(latency) wordErrors=\(errors)")
        XCTAssertLessThan(initial, .seconds(3.5))
        XCTAssertGreaterThan(previews, 1)
        XCTAssertLessThan(latency, .seconds(2))
        XCTAssertLessThanOrEqual(errors, 1)
    }

    @MainActor
    func testOnlyVerifiedSpeechReachesPreviewAndFinalResult() async throws {
        try requireModels()
        let folder = try folder()
        let vault = VoiceVault(directory: folder.appending(path: "test-vault"), keys: TemporaryKey())
        let service = VoiceService(directory: Self.models, vault: vault)
        let example = try samples(synthesize(folder, "profile", "Samantha", Self.sample))
        let profile = try await service.enroll(Array(example.prefix(128_000)))
        try await service.save(profile)
        await service.unload()
        let restored = try await service.restore()
        let target = try synthesize(folder, "request", "Samantha", Self.request, rate: 48_000)
        let background = try synthesize(folder, "other", "Daniel",
            "The purple giraffe ate yellow bananas near the ocean while the train was passing by.", rate: 48_000)
        let combined = try blend(target, background, in: folder)
        try await ParakeetService.shared.prepare(at: ParakeetTests.directory)
        for engine in [SpeechEngine.parakeet, .analyzer] {
            if engine == .analyzer && ProcessInfo.processInfo.environment["FLOW_LOCAL_SPEECH_TEST"] != "1" { continue }
            var leak: [String] = []
            do {
                _ = try await LocalSpeech.transcribeFixture(background, engine: engine, realtime: false,
                    voice: restored, voiceService: service) { leak.append($0) }
                XCTFail("A different voice was accepted by \(engine)")
            } catch VoiceError.noMatch { }
            XCTAssertTrue(leak.isEmpty)
            for file in [target, combined] {
                var previews: [String] = []
                let final = try await LocalSpeech.transcribeFixture(file, engine: engine, realtime: false,
                    review: true, voice: restored, voiceService: service) { previews.append($0) }
                let words = RecognitionBenchmark.words(final)
                let everything = RecognitionBenchmark.words(previews.joined(separator: " ") + " " + final)
                XCTAssertFalse(previews.isEmpty)
                XCTAssertTrue(words.contains("tomorrow"), "\(engine) \(file.lastPathComponent)")
                XCTAssertTrue(words.contains("report"), "\(engine) \(file.lastPathComponent)")
                XCTAssertTrue(Set(everything).isDisjoint(with: ["purple", "giraffe", "bananas", "ocean", "train"]))
            }
        }
        try await service.forget()
        XCTAssertFalse(vault.exists)
    }

    private static let sample = "I'm heading into the city this morning. If the traffic is light, I'll call you when I get there. We can have lunch together."
    private static let request = "Please send the report tomorrow morning. I will review the proposal and call the team after lunch."

    private func synthesize(_ root: URL, _ name: String, _ speaker: String,
                            _ phrase: String, rate: Int = 16_000) throws -> URL {
        let url = root.appending(path: name + ".wav")
        let say = Process()
        say.executableURL = URL(filePath: "/usr/bin/say")
        say.arguments = ["-v", speaker, "-o", url.path, "--data-format=LEI16@\(rate)", phrase]
        try say.run()
        say.waitUntilExit()
        XCTAssertEqual(say.terminationStatus, 0)
        return url
    }

    private func samples(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        return Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
    }

    private func blend(_ target: URL, _ background: URL, in root: URL) throws -> URL {
        let a = try samples(target), b = try samples(background)
        let url = root.appending(path: "overlap.wav")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let data = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(a.count)))
        data.frameLength = data.frameCapacity
        let channel = try XCTUnwrap(data.floatChannelData?[0])
        for i in a.indices { channel[i] = 0.7 * a[i] + (i < b.count ? 0.28 * b[i] : 0) }
        try file.write(from: data)
        return url
    }
}
