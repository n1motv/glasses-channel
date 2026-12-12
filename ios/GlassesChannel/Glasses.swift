import MWDATCamera
import MWDATCore
import MWDATSpeech
import SwiftUI
import UIKit

/// The glasses, through Meta's Wearables Device Access Toolkit: registration with Meta AI,
/// camera permission, and a live camera stream whose latest frame becomes the question's photo.
@MainActor
final class Glasses: ObservableObject {
    @Published private(set) var registration: RegistrationState = .unavailable
    @Published private(set) var deviceCount = 0
    @Published private(set) var cameraGranted = false
    @Published private(set) var sessionState = "arrêtée"
    @Published private(set) var streamState = "arrêtée"
    @Published private(set) var isStreaming = false
    @Published private(set) var preview: UIImage?
    /// Set when the video stream fails for lack of the glasses' Wi-Fi (e.g. a free Apple ID
    /// cannot get the Hotspot capability). Photos then go through the standalone Photo path.
    @Published private(set) var wifiVideoUnavailable = false
    @Published private(set) var stillState = "arrêtée"
    @Published var lastError: String?

    /// False when Wearables.configure() failed; nothing else here is usable then.
    let available: Bool

    /// Kept for the app's lifetime: it finds the glasses asynchronously, so a selector created
    /// right before createSession() is always empty and fails with noEligibleDevice.
    private var selector: AutoDeviceSelector?
    private var startTask: Task<Void, Never>?
    private var session: DeviceSession?
    private var camera: Camera?
    private var tokens = ListenerTokenBag()
    private var cameraTokens = ListenerTokenBag()
    private var latestFrame: VideoFrame?
    private var latestFrameAt = Date.distantPast
    private var lastPreviewAt = Date.distantPast
    private var photoState: PhotoState = .stopped
    private var photoWaiter: CheckedContinuation<Data?, Never>?
    private var watchers: [Task<Void, Never>] = []

    init(available: Bool) {
        self.available = available
        guard available else { return }
        let wearables = Wearables.shared
        registration = wearables.registrationState
        deviceCount = wearables.devices.count
        selector = AutoDeviceSelector(wearables: wearables)
        watchers.append(Task { [weak self] in
            for await state in wearables.registrationStateStream() {
                self?.registration = state
                if state == .registered { await self?.refreshCameraPermission() }
            }
        })
        watchers.append(Task { [weak self] in
            for await devices in wearables.devicesStream() {
                self?.deviceCount = devices.count
            }
        })
    }

    var registrationLabel: String {
        guard available else { return "Kit Meta indisponible" }
        switch registration {
        case .registered: return "Reliée à Meta AI"
        case .registering: return "Enregistrement…"
        case .available: return "Pas encore reliée"
        case .unavailable: return "Meta AI introuvable"
        }
    }

    // MARK: Registration and permission (both go through the Meta AI app)

    func register() {
        guard available else { return }
        Task {
            do {
                try await Wearables.shared.startRegistration()
            } catch {
                lastError = error.localizedDescription
            }
        }
    }

    func unregister() {
        guard available else { return }
        stopCamera()
        Task {
            do {
                try await Wearables.shared.startUnregistration()
            } catch {
                lastError = error.localizedDescription
            }
        }
    }

    func handle(url: URL) {
        guard available,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.queryItems?.contains(where: { $0.name == "metaWearablesAction" }) == true
        else { return }
        Task {
            do {
                _ = try await Wearables.shared.handleUrl(url)
                await refreshCameraPermission()
            } catch {
                lastError = error.localizedDescription
            }
        }
    }

    func refreshCameraPermission() async {
        guard available else { return }
        do {
            cameraGranted = try await Wearables.shared.checkPermissionStatus(.camera) == .granted
        } catch {
            cameraGranted = false
        }
    }

    func requestCameraPermission() {
        guard available else { return }
        Task {
            do {
                cameraGranted = try await Wearables.shared.requestPermission(.camera) == .granted
            } catch {
                lastError = error.localizedDescription
            }
        }
    }

    // MARK: Hands-free: the glasses transcribe what they hear, all the time

    @Published private(set) var hearingState = "arrêtée"
    /// Language the glasses transcribe in. It is set on the glasses; an app cannot choose it.
    @Published private(set) var hearingLanguage = "—"
    @Published private(set) var lastHeard = "—"
    /// Every transcription: the text, and whether the sentence is finished.
    var onHeard: ((String, Bool) -> Void)?
    private var hearingTask: Task<Void, Never>?
    private var speech: Speech?
    private var speechTokens = ListenerTokenBag()
    private var sessionChangedAt = Date.distantPast
    private var lastWordsAt = Date.distantPast
    private var reopenAfter = Date.distantPast

    /// Not listening, to save the glasses' battery, until `wake()`.
    @Published private(set) var isStandby = false
    @Published private(set) var battery = "—"
    var standbyMinutes = 0
    var onStandby: (() -> Void)?
    private var lastUsedAt = Date()
    private var takenOff = false
    private var batteryStart: (at: Date, level: Int)?

    /// The user wants Claude: listen again, or stay awake longer.
    func wake() {
        lastUsedAt = Date()
        guard isStandby else { return }
        isStandby = false
        if hearingTask != nil { keepHearing() }
    }

    /// Off the nose or folded: nobody to listen to.
    private func isTakenOff(_ device: Device?) -> Bool {
        guard let device else { return false }
        return device.donState == .doffed || device.hingeState == .closed
    }

    /// The level, and how fast it drops since listening started or the last charge.
    private func measureBattery(_ device: Device?) {
        guard let device, let level = device.batteryLevel else { return }
        if batteryStart == nil || level > batteryStart!.level { batteryStart = (Date(), level) }
        let start = batteryStart!
        let hours = Date().timeIntervalSince(start.at) / 3600
        let text = hours < 0.15 ? "\(level) %" : "\(level) % (\(Int((Double(start.level - level) / hours).rounded())) % par heure)"
        if battery != text { battery = text }
    }

    var isHearing: Bool { speech?.state == .started }

    /// Asks through the Meta AI app, so only call it after a tap.
    func allowMicrophone() async -> Bool {
        guard available else { return false }
        do {
            if try await Wearables.shared.checkPermissionStatus(.microphone) == .granted { return true }
            return try await Wearables.shared.requestPermission(.microphone) == .granted
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    func startHearing() {
        guard available, hearingTask == nil else { return }
        stopCamera()
        isStandby = false
        lastUsedAt = Date()
        batteryStart = nil
        reopenAfter = Date().addingTimeInterval(2)
        hearingTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.keepHearing()
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    func stopHearing() {
        hearingTask?.cancel()
        hearingTask = nil
        stopCamera()
        hearingState = "arrêtée"
    }

    /// Every two seconds: move one step closer to "listening". Folding the glasses, a tap on
    /// the temple or Meta AI can end the session or the transcription at any time.
    private func keepHearing() {
        let now = Date()
        let device = selector?.activeDevice.flatMap { Wearables.shared.deviceForIdentifier($0) }
        measureBattery(device)
        if isTakenOff(device) {
            rest("lunettes retirées")
            takenOff = true
            return
        }
        if takenOff {
            takenOff = false
            wake()
        }
        if !isStandby, standbyMinutes > 0, now.timeIntervalSince(lastUsedAt) > Double(standbyMinutes) * 60 {
            isStandby = true
            rest("en veille")
            onStandby?()
        }
        if isStandby {
            rest("en veille")
            return
        }
        AudioSession.holdBackground()
        guard let session else {
            hearingState = "attend les lunettes"
            if now > reopenAfter, registration == .registered, selector?.activeDevice != nil { startCamera() }
            return
        }
        switch session.state {
        case .started:
            if let speech {
                // After a pause or "Hey Meta" the glasses can stay "started" but hear nothing,
                // so start afresh after a minute without a word.
                if speech.state == .stopped || (now.timeIntervalSince(lastWordsAt) > 60 && camera == nil) { detachSpeech() }
            } else if now.timeIntervalSince(sessionChangedAt) > 1.5 {
                attachSpeech(to: session) // fails when done right after the session starts
            }
        case .paused:
            detachSpeech()
            session.resume()
        default:
            if now.timeIntervalSince(sessionChangedAt) > 30 { stopCamera() }
        }
    }

    /// Close everything that uses the glasses' battery.
    private func rest(_ state: String) {
        if session != nil { stopCamera() }
        AudioSession.letGoOfBackground()
        if hearingState != state { hearingState = state }
    }

    private func attachSpeech(to session: DeviceSession) {
        do {
            guard let speech = try session.addSpeech() else {
                hearingState = "indisponible sur ces lunettes"
                return
            }
            self.speech = speech
            lastWordsAt = Date()
            speech.statePublisher.listen { [weak self] state in
                Task { @MainActor in self?.hearingState = state == .started ? "active" : state.description }
            }.store(in: speechTokens)
            speech.localePublisher.listen { [weak self] locale in
                Task { @MainActor in self?.hearingLanguage = locale }
            }.store(in: speechTokens)
            speech.errorPublisher.listen { [weak self] error in
                Task { @MainActor in self?.lastError = "Écoute : \(error.description)" }
            }.store(in: speechTokens)
            speech.transcriptionPublisher.listen { [weak self] result in
                Task { @MainActor in self?.transcribed(result) }
            }.store(in: speechTokens)
            speech.start()
        } catch {
            hearingState = error.localizedDescription
        }
    }

    private func transcribed(_ result: TranscriptionResult) {
        let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return } // sent about three times a second in silence
        lastWordsAt = Date()
        lastHeard = text
        onHeard?(text, result.isFinal)
    }

    private func detachSpeech() {
        guard let speech else { return }
        speechTokens.clear()
        speechTokens = ListenerTokenBag()
        speech.stop()
        try? session?.removeSpeech()
        self.speech = nil
        hearingState = "redémarrage…"
    }

    /// Camera on for one photo, then off: its light and battery use should not last all day.
    private func handsFreePhoto() async -> Data? {
        wake()
        for _ in 0..<30 where session?.state != .started {
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        guard session?.state == .started else { return nil }
        if camera == nil { attachCamera() }
        defer { detachCamera() }
        for _ in 0..<50 where !isStreaming {
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        guard isStreaming, let stream = camera?.stream else { return nil }
        let photo = await nextPhoto(timeout: 8) { _ = stream.capturePhoto(format: .jpeg) }
        return photo ?? snapshotJPEG()
    }

    private func detachCamera() {
        camera?.stop()
        camera = nil
        cameraTokens.clear()
        cameraTokens = ListenerTokenBag()
        latestFrame = nil
        preview = nil
        isStreaming = false
        streamState = "arrêtée"
        photoState = .stopped
        stillState = "arrêtée"
    }

    // MARK: Camera stream

    func startCamera() {
        guard available, session == nil, startTask == nil, let selector else { return }
        lastError = nil
        startTask = Task { [weak self] in
            for _ in 0..<50 where selector.activeDevice == nil && !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            guard let self, !Task.isCancelled else { return }
            self.startTask = nil
            guard selector.activeDevice != nil else {
                self.lastError = "Lunettes pas prêtes : \(self.deviceDetails)"
                return
            }
            self.startSession(with: selector)
        }
    }

    /// Link and firmware state of each known pair, to explain why none can be used.
    private var deviceDetails: String {
        let wearables = Wearables.shared
        let details = wearables.devices.compactMap { wearables.deviceForIdentifier($0) }
            .map { "\($0.nameOrId()), lien \($0.linkState), version \($0.compatibility())" }
        return details.isEmpty ? "aucune paire connue" : details.joined(separator: " ; ")
    }

    private func startSession(with selector: AutoDeviceSelector) {
        do {
            let s = try Wearables.shared.createSession(deviceSelector: selector)
            session = s
            sessionChangedAt = Date()
            s.statePublisher.listen { [weak self] state in
                Task { @MainActor in self?.sessionChanged(state) }
            }.store(in: tokens)
            s.errorPublisher.listen { [weak self] error in
                Task { @MainActor in self?.lastError = error.description }
            }.store(in: tokens)
            try s.start()
        } catch {
            lastError = error.localizedDescription
            cleanup()
        }
    }

    func stopCamera() {
        startTask?.cancel()
        startTask = nil
        let closing = session
        cleanup()
        closing?.stop()
    }

    /// Where the last question's glasses photo came from, for the diagnostics screen.
    @Published private(set) var lastPhotoRoute = "—"

    /// A photo of what the user sees: a fresh video frame when the stream runs, otherwise a
    /// still from the standalone Photo capability (which may work without the glasses' Wi-Fi;
    /// Meta's docs do not say, so phase 3 finds out).
    func photoForQuestion() async -> Data? {
        if hearingTask != nil {
            let photo = await handsFreePhoto()
            lastPhotoRoute = photo == nil ? "aucune (la caméra n'a pas répondu)" : "photo mains libres"
            return photo
        }
        if camera == nil, registration == .registered {
            // Not started yet (or stopped): start it now rather than send no photo.
            startCamera()
            for _ in 0..<40 where camera == nil {
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
        }
        if let jpeg = snapshotJPEG() {
            lastPhotoRoute = "vidéo des lunettes"
            return jpeg
        }
        let still = await captureStill()
        lastPhotoRoute = still == nil ? "aucune (vidéo et photo seule ont échoué)" : "photo seule des lunettes"
        return still
    }

    /// The most recent frame as a JPEG, if it is fresh enough to describe what the user sees now.
    func snapshotJPEG(maxAge: TimeInterval = 3) -> Data? {
        guard let frame = latestFrame, Date().timeIntervalSince(latestFrameAt) <= maxAge,
              let image = frame.makeUIImage()
        else { return nil }
        return image.jpegData(compressionQuality: 0.7)
    }

    private func sessionChanged(_ state: DeviceSessionState) {
        sessionState = state.description
        sessionChangedAt = Date()
        switch state {
        case .started:
            if camera == nil, hearingTask == nil { attachCamera() }
        case .stopped:
            cleanup()
            // Reopening at once after folding or "Hey Meta" only gets the session ended again.
            reopenAfter = Date().addingTimeInterval(15)
        default:
            break
        }
    }

    private func attachCamera() {
        guard let s = session else { return }
        do {
            // Hands-free only needs the stream to take one photo, so keep it light. Raw frames
            // stop when the phone is locked; HEVC does not.
            let config = hearingTask == nil
                ? StreamConfiguration(videoCodec: .raw, resolution: .high, frameRate: 15)
                : StreamConfiguration(videoCodec: .hvc1, resolution: .medium, frameRate: 7)
            guard let cam = try s.addCamera(config: config) else {
                lastError = "La session des lunettes n'est pas prête pour la caméra."
                return
            }
            camera = cam
            let stream = cam.stream
            stream.statePublisher.listen { [weak self] state in
                Task { @MainActor in self?.streamChanged(state) }
            }.store(in: cameraTokens)
            stream.videoFramePublisher.listen { [weak self] frame in
                Task { @MainActor in self?.received(frame) }
            }.store(in: cameraTokens)
            stream.photoDataPublisher.listen { [weak self] photo in
                Task { @MainActor in self?.finishStill(PhoneCamera.shrink(photo.data)) }
            }.store(in: cameraTokens)
            stream.errorPublisher.listen { [weak self] error in
                Task { @MainActor in self?.streamFailed(error) }
            }.store(in: cameraTokens)

            let photo = cam.photo
            photo.statePublisher.listen { [weak self] state in
                Task { @MainActor in self?.photoChanged(state) }
            }.store(in: cameraTokens)
            photo.photoDataPublisher.listen { [weak self] capture in
                Task { @MainActor in self?.finishStill(PhoneCamera.shrink(capture.imageData)) }
            }.store(in: cameraTokens)
            photo.errorPublisher.listen { [weak self] error in
                Task { @MainActor in
                    self?.lastError = "Photo des lunettes : \(error.description)"
                    self?.finishStill(nil)
                }
            }.store(in: cameraTokens)

            stream.start()
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func streamFailed(_ error: StreamError) {
        if case .deviceNotConnected = error {
            // No Wi-Fi link to the glasses: free the camera for standalone photos.
            wifiVideoUnavailable = true
            camera?.stream.stop()
            lastError = "Vidéo des lunettes indisponible (leur Wi-Fi). Les photos passeront par la photo seule, si elle marche."
        } else {
            lastError = error.description
        }
    }

    private func photoChanged(_ state: PhotoState) {
        photoState = state
        switch state {
        case .stopped: stillState = "arrêtée"
        case .starting: stillState = "démarrage…"
        case .started: stillState = "prête"
        case .stopping: stillState = "arrêt…"
        @unknown default: stillState = "inconnue"
        }
    }

    private func captureStill(timeout: TimeInterval = 20) async -> Data? {
        guard let cam = camera else { return nil }
        let photo = cam.photo
        if photoState != .started {
            // Video and stills compete for the camera.
            cam.stream.stop()
            photo.start()
            for _ in 0..<40 where photoState != .started {
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            guard photoState == .started else {
                lastError = "La photo seule des lunettes n'a pas démarré (état : \(stillState))."
                return nil
            }
        }
        return await nextPhoto(timeout: timeout) { photo.capturePhoto(resolution: .medium, quality: .medium) }
    }

    private func nextPhoto(timeout: TimeInterval, capture: () -> Void) async -> Data? {
        finishStill(nil) // never leave an older waiter hanging
        return await withCheckedContinuation { continuation in
            photoWaiter = continuation
            capture()
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in
                Task { @MainActor in self?.finishStill(nil) }
            }
        }
    }

    private func finishStill(_ data: Data?) {
        let waiter = photoWaiter
        photoWaiter = nil
        waiter?.resume(returning: data)
    }

    private func streamChanged(_ state: StreamState) {
        isStreaming = state == .streaming
        switch state {
        case .stopping: streamState = "arrêt…"
        case .stopped: streamState = "arrêtée"
        case .waitingForDevice: streamState = "attend les lunettes"
        case .starting: streamState = "démarrage…"
        case .streaming: streamState = "en direct"
        case .paused: streamState = "en pause"
        }
    }

    private func received(_ frame: VideoFrame) {
        latestFrame = frame
        latestFrameAt = Date()
        // A few preview updates per second are plenty and keep the main thread free.
        if latestFrameAt.timeIntervalSince(lastPreviewAt) > 0.25 {
            lastPreviewAt = latestFrameAt
            preview = frame.makeUIImage()
        }
    }

    private func cleanup() {
        finishStill(nil)
        detachSpeech()
        detachCamera()
        tokens.clear()
        tokens = ListenerTokenBag()
        session = nil
        sessionState = "arrêtée"
    }
}
