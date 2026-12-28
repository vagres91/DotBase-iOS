import Foundation
import AVFoundation
import MediaPlayer
import UIKit


/// Equalizer settings — same 10 bands and presets as desktop DotBase.
struct EQState: Codable, Equatable {
    var on = false
    var preset = "Flat"
    var gains: [Float] = Array(repeating: 0, count: 10)

    static let bands: [Float] = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    static let presets: [(String, [Float])] = [
        ("Flat", [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
        ("Bass boost", [6, 5, 4, 2, 0, 0, 0, 0, 0, 0]),
        ("Treble boost", [0, 0, 0, 0, 0, 0, 2, 4, 5, 6]),
        ("Vocal", [-2, -2, -1, 1, 3, 4, 3, 1, 0, -1]),
        ("Rock", [5, 4, 2, -1, -2, -1, 2, 4, 5, 5]),
        ("Pop", [-1, 1, 3, 4, 3, 0, -1, -1, 1, 2]),
        ("Electronic", [5, 4, 1, 0, -2, 2, 1, 2, 4, 5]),
        ("Hip-Hop", [5, 4, 2, 3, -1, -1, 1, -1, 2, 3]),
        ("Acoustic", [4, 4, 3, 1, 1, 1, 3, 3, 3, 2]),
        ("Loudness", [6, 4, 0, 0, -1, 0, -1, 0, 4, 2])
    ]
}

/// Sleep timer: a time, or the end of the current song (desktop "End of this song").
enum SleepMode: Equatable {
    case at(Date)
    case endOfSong
}

/// Playback position lives in its own object so lists don't redraw four times a second.
@MainActor
final class Clock: ObservableObject {
    @Published var time: Double = 0
    @Published var duration: Double = 0
    /// "12m", "40s", "Song" or "" — shown next to the moon button.
    @Published var sleepLabel = ""
}

/// Plays through AVAudioEngine so the equalizer can sit between the song and the speaker.
@MainActor
final class Player: ObservableObject {
    static let shared = Player()
    enum RepeatMode: Int { case off, all, one }

    @Published private(set) var queue: [QItem] = []
    @Published private(set) var index = 0
    @Published private(set) var isPlaying = false
    @Published private(set) var shuffle = false
    @Published private(set) var repeatMode: RepeatMode = .off
    @Published private(set) var lyrics: [LyricLine]?
    @Published private(set) var eq = EQState()
    @Published private(set) var sleep: SleepMode?
    @Published private(set) var outputName = "iPhone"
    @Published private(set) var outputIcon = "iphone"
    /// True while playing to AirPlay (a TV, HomePod…). AirPlay 2 only takes audio from Apple's own
    /// streaming player, so we switch to AVPlayer there; the equalizer can't be applied in that mode.
    @Published private(set) var air = false
    /// Set while the music plays on the computer: this phone only shows it and sends the buttons there.
    @Published private(set) var remoteDevice: String?
    private var remoteSongID: String?
    @Published var showFull = false
    /// Set by a tap on the artist name in the big player: the open tab shows that artist's songs.
    @Published var openArtist: String?
    let clock = Clock()

    var current: Track? { queue.indices.contains(index) ? queue[index].track : nil }
    var upNext: [QItem] { queue.indices.contains(index) ? Array(queue[(index + 1)...]) : [] }

    private var original: [Track] = []
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let eqUnit = AVAudioUnitEQ(numberOfBands: 10)
    private let avp = AVPlayer()
    private var avpTrackID: String?
    /// The AirPlay list is open: stay on AVPlayer so a TV can connect (AirPlay 2 needs it).
    private var pickerOpen = false
    private var pickerWatch: Task<Void, Never>?
    private var pickerWatching = false
    private var file: AVAudioFile?
    private var format: AVAudioFormat?
    /// Song position (seconds) where the current scheduled segment starts.
    private var segStart: Double = 0
    /// Bumped whenever scheduled audio is thrown away, so its "finished" callback is ignored.
    private var gen = 0
    private var ticker: Timer?
    private var observers: [NSObjectProtocol] = []
    private var counted = false
    private var artwork: UIImage?
    private var lastSave = Date.distantPast

    private init() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, policy: .longFormAudio)
        engine.attach(node)
        engine.attach(eqUnit)
        engine.connect(node, to: eqUnit, format: nil)
        engine.connect(eqUnit, to: engine.mainMixerNode, format: nil)
        if let d = UserDefaults.standard.data(forKey: "eq"), let e = try? JSONDecoder().decode(EQState.self, from: d), e.gains.count == 10 {
            eq = e
        }
        setupEQ()

        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)   // keeps ticking while a list is being scrolled
        ticker = t

        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
            let typeRaw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let optRaw = n.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt
            MainActor.assumeIsolated {
                guard let self, let typeRaw, let type = AVAudioSession.InterruptionType(rawValue: typeRaw) else { return }
                if type == .began {
                    self.halt()
                    self.isPlaying = false
                    self.updateNowPlaying()
                } else if let optRaw, AVAudioSession.InterruptionOptions(rawValue: optRaw).contains(.shouldResume) {
                    self.play()
                }
            }
        })
        observers.append(nc.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] n in
            let raw = n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            MainActor.assumeIsolated {
                // Headphones unplugged → pause, like every music app.
                if let raw, AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable { self?.pause() }
                self?.updateOutput()
                self?.switchBackendIfNeeded()
            }
        })
        observers.append(nc.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] n in
            let item = n.object as AnyObject?
            MainActor.assumeIsolated {
                guard let self, self.air, self.isPlaying, item === self.avp.currentItem else { return }
                self.ended()
            }
        })
        observers.append(nc.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.engineChanged() }
        })
        avp.automaticallyWaitsToMinimizeStalling = false
        setupRemote()
        updateOutput()
        air = Player.routeIsAirPlay()
        restore()
    }

    // MARK: Engine

    private func startEngine() {
        try? AVAudioSession.sharedInstance().setActive(true)
        if !engine.isRunning { try? engine.start() }
    }

    /// Current position in the song.
    private var position: Double {
        if air {
            guard avpTrackID == current?.id else { return segStart }
            let s = avp.currentTime().seconds
            return s.isFinite ? min(max(0, s), max(clock.duration, 0)) : segStart
        }
        if node.isPlaying, let nt = node.lastRenderTime, nt.isSampleTimeValid,
           let pt = node.playerTime(forNodeTime: nt), pt.sampleRate > 0 {
            let p = segStart + Double(pt.sampleTime) / pt.sampleRate
            return min(max(0, p), max(clock.duration, 0))
        }
        // iOS stopped the engine (another app's sound, a call, Siri…): the node can't tell where it was,
        // so keep the last spot we saw. Without this the song jumped back to the start.
        if isPlaying && !engine.isRunning { return clock.time }
        return segStart
    }

    /// Queue the song from `t` seconds on (does not start playing).
    private func schedule(from t: Double) {
        gen += 1
        let g = gen
        node.stop()
        guard let f = file else { return }
        let sr = f.processingFormat.sampleRate
        let start = AVAudioFramePosition(max(0, t) * sr)
        segStart = Double(start) / sr
        guard start < f.length else { return }
        let count = AVAudioFrameCount(f.length - start)
        node.scheduleSegment(f, startingFrame: start, frameCount: count, at: nil,
                             completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor in self?.segmentDone(g) }
        }
    }

    /// Stop the audio but remember where we were.
    private func halt() {
        let t = position
        gen += 1
        node.stop()
        avp.pause()
        segStart = t
        clock.time = t
    }

    /// Start the sound from `t` seconds with whichever backend fits the output.
    private func startAt(_ t: Double) {
        if air {
            gen += 1
            node.stop()
            if engine.isRunning { engine.pause() }
            guard let cur = current else { return }
            if avpTrackID != cur.id {
                avp.replaceCurrentItem(with: AVPlayerItem(url: Library.shared.url(for: cur)))
                avpTrackID = cur.id
            }
            try? AVAudioSession.sharedInstance().setActive(true)
            avp.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            segStart = t
            avp.play()
        } else {
            avp.pause()
            startEngine()
            schedule(from: t)
            node.play()
        }
    }

    nonisolated private static func routeIsAirPlay() -> Bool {
        AVAudioSession.sharedInstance().currentRoute.outputs.contains { $0.portType == .airPlay }
    }

    /// The output changed to or from AirPlay: carry on at the same spot with the other backend.
    private func switchBackendIfNeeded() {
        if pickerOpen || pickerWatching { return }
        let now = Player.routeIsAirPlay()
        guard now != air else { return }
        useAir(now)
        if now && eq.on { Library.shared.toast = "Equalizer is off while using AirPlay" }
    }

    private func useAir(_ on: Bool) {
        guard on != air else { return }
        let t = position
        let was = isPlaying
        halt()
        air = on
        clock.time = t
        segStart = t
        if was { startAt(t) }
    }

    /// Called when the AirPlay list opens. Samsung / LG TVs (AirPlay 2) only connect when the
    /// sound already comes from Apple's player, so switch to it before a device is picked.
    func routePickerWillOpen() {
        pickerWatch?.cancel()
        pickerWatching = false
        pickerOpen = true
        try? AVAudioSession.sharedInstance().setActive(true)
        useAir(true)
    }

    /// The list closed. A TV can take a few seconds to connect; only go back to the equalizer
    /// engine if no AirPlay device is in use after that.
    func routePickerDidClose() {
        pickerOpen = false
        pickerWatch?.cancel()
        pickerWatching = true
        pickerWatch = Task { [weak self] in
            for _ in 0..<20 {
                try? await Task.sleep(nanoseconds: 500_000_000)
                if Task.isCancelled { return }
                if Player.routeIsAirPlay() {
                    self?.pickerWatching = false
                    self?.updateOutput()
                    if self?.eq.on == true { Library.shared.toast = "Equalizer is off while using AirPlay" }
                    return
                }
            }
            self?.pickerWatching = false
            self?.updateOutput()
            self?.useAir(false)
        }
    }

    private func segmentDone(_ g: Int) {
        guard g == gen, isPlaying else { return }
        ended()
    }

    /// AirPods connected, Bluetooth switched, … — iOS restarts the engine; pick up where we were.
    private func engineChanged() {
        let t = clock.time
        gen += 1
        if isPlaying && !air {
            startEngine()
            schedule(from: t)
            node.play()
        } else if !isPlaying {
            segStart = t
        }
    }

    private func useFormat(_ fmt: AVAudioFormat) {
        if let f = format, f == fmt { return }
        let wasRunning = engine.isRunning
        engine.stop()
        engine.disconnectNodeOutput(node)
        engine.disconnectNodeOutput(eqUnit)
        engine.connect(node, to: eqUnit, format: fmt)
        engine.connect(eqUnit, to: engine.mainMixerNode, format: fmt)
        format = fmt
        if wasRunning { try? engine.start() }
    }

    // MARK: Start playing

    /// shuffled: nil keeps the current shuffle setting.
    func play(_ list: [Track], start: Int = 0, shuffled: Bool? = nil) {
        guard !list.isEmpty else { return }
        if remoteDevice != nil {
            // Like Spotify Connect: picking a song while the computer is playing plays it there.
            let s = min(max(start, 0), list.count - 1)
            Task { await ComputerLink.shared.playOnComputer(Array(list[s...]) + Array(list[..<s]), position: 0) }
            return
        }
        original = list
        shuffle = shuffled ?? shuffle
        let s = min(max(start, 0), list.count - 1)
        if shuffle {
            var rest = list.map { QItem(track: $0) }
            let first = rest.remove(at: s)
            rest.shuffle()
            queue = [first] + rest
            index = 0
        } else {
            queue = list.map { QItem(track: $0) }
            index = s
        }
        load(autoplay: true)
    }

    func shuffleAll(_ list: [Track]) {
        guard !list.isEmpty else { return }
        play(list, start: Int.random(in: 0..<list.count), shuffled: true)
    }

    private func load(autoplay: Bool, at start: Double = 0) {
        gen += 1
        node.stop()
        avp.pause()
        avp.replaceCurrentItem(with: nil)
        avpTrackID = nil
        guard let t = current else {
            file = nil
            isPlaying = false
            clock.time = 0
            clock.duration = 0
            segStart = 0
            lyrics = nil
            engine.pause()
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            saveState()
            return
        }
        let url = Library.shared.url(for: t)
        guard let f = try? AVAudioFile(forReading: url) else {
            file = nil
            isPlaying = false
            clock.time = 0
            clock.duration = t.duration
            segStart = 0
            Library.shared.toast = "Can't play “\(t.title)”"
            updateNowPlaying()
            return
        }
        file = f
        useFormat(f.processingFormat)
        let sr = f.processingFormat.sampleRate
        clock.duration = sr > 0 ? Double(f.length) / sr : t.duration
        clock.time = start
        segStart = start
        counted = false
        if autoplay { startAt(start) }
        isPlaying = autoplay
        lyrics = nil
        artwork = nil
        let id = t.id
        Task {
            let l = await Lyrics.load(url: url, title: t.title, artist: t.artist, album: t.album, duration: t.duration)
            let img = await ArtLoader.load(t)
            guard self.current?.id == id else { return }
            self.lyrics = l
            self.artwork = img
            self.updateNowPlaying()
        }
        updateNowPlaying()
        saveState()
    }

    // MARK: Transport

    func play() {
        if remoteDevice != nil { remoteCmd("play") { self.isPlaying = true }; return }
        guard current != nil else { return }
        if file == nil { load(autoplay: true, at: clock.time); return }
        if isPlaying && (air ? avp.rate > 0 : node.isPlaying) { return }
        startAt(clock.time >= clock.duration - 0.2 ? 0 : clock.time)
        isPlaying = true
        updateNowPlaying()
    }

    func pause() {
        if remoteDevice != nil { remoteCmd("pause") { self.isPlaying = false }; return }
        if isPlaying { halt() }
        isPlaying = false
        engine.pause()   // lets iOS suspend the app while paused, like before
        updateNowPlaying()
        saveState()
    }

    func toggle() { isPlaying ? pause() : play() }

    private func remoteCmd(_ c: String, optimistic: () -> Void) {
        optimistic()
        updateNowPlaying()
        ComputerLink.shared.command(c)
    }

    /// Where we are in the song right now (for handing it to the computer).
    var currentPosition: Double { position }

    func next() {
        if remoteDevice != nil { remoteCmd("next") {}; return }
        advance(user: true)
    }

    private func advance(user: Bool) {
        guard !queue.isEmpty else { return }
        if index + 1 < queue.count {
            index += 1
            load(autoplay: isPlaying || !user)
        } else {
            index = 0
            load(autoplay: repeatMode == .all ? isPlaying : (user && isPlaying))
        }
    }

    /// force: always go to the previous song (swipe), instead of restarting after 3 s.
    func previous(force: Bool = false) {
        if remoteDevice != nil { remoteCmd("prev") {}; return }
        if !force && clock.time > 3 { seek(0); return }
        if index > 0 {
            index -= 1
            load(autoplay: isPlaying)
        } else if repeatMode == .all && queue.count > 1 {
            index = queue.count - 1
            load(autoplay: isPlaying)
        } else {
            seek(0)
        }
    }

    private func ended() {
        if sleep == .endOfSong {
            sleepOff()
            halt()
            isPlaying = false
            seekQuiet(0)
            engine.pause()
            updateNowPlaying()
            Library.shared.toast = "Music stopped. Good night!"
            return
        }
        if repeatMode == .one {
            counted = false
            clock.time = 0
            startAt(0)
        } else {
            advance(user: false)
        }
    }

    func seek(_ s: Double) {
        if remoteDevice != nil {
            let v = max(0, min(s, max(clock.duration - 0.5, 0)))
            remoteCmd("seek:" + String(format: "%.1f", v)) { self.clock.time = v }
            return
        }
        seekQuiet(s)
        if isPlaying { startAt(clock.time) }
        updateNowPlaying()
    }

    private func seekQuiet(_ s: Double) {
        let d = clock.duration
        let v = max(0, d > 0 ? min(s, d - 0.2) : s)
        clock.time = v
        segStart = v
    }

    func toggleShuffle() {
        shuffle.toggle()
        defer { saveState() }
        guard queue.indices.contains(index) else { return }
        // Songs added by hand that haven't played yet stay right after the current one, in their order.
        let added = queue[(index + 1)...].filter(\.queued)
        if shuffle {
            // A brand new order every time shuffle is turned on: start again from the whole list.
            let cur = queue[index]
            var rest: [QItem]
            if !original.isEmpty, let i = original.firstIndex(where: { $0.id == cur.track.id }) {
                var o = original
                o.remove(at: i)
                rest = o.map { QItem(track: $0) }
            } else {
                rest = queue.enumerated().filter { $0.offset != index && !($0.offset > index && $0.element.queued) }.map(\.element)
            }
            rest.shuffle()
            queue = [cur] + added + rest
            index = 0
        } else if !original.isEmpty, let cur = current {
            var items = original.map { QItem(track: $0) }
            if let i = items.firstIndex(where: { $0.track.id == cur.id }) {
                items.insert(contentsOf: added, at: i + 1)
                queue = items
                index = i
            }
        }
    }

    func cycleRepeat() {
        repeatMode = RepeatMode(rawValue: (repeatMode.rawValue + 1) % 3) ?? .off
        saveState()
    }

    // MARK: Queue

    func jump(to i: Int) {
        guard queue.indices.contains(i) else { return }
        if remoteDevice != nil { return }
        index = i
        load(autoplay: true)
    }

    func playNext(_ tracks: [Track]) {
        guard current != nil else { play(tracks, start: 0, shuffled: false); return }
        queue.insert(contentsOf: tracks.map { QItem(track: $0, queued: true) }, at: index + 1)
        saveState()
    }

    func addToQueue(_ tracks: [Track]) {
        guard current != nil else { play(tracks, start: 0, shuffled: false); return }
        queue.append(contentsOf: tracks.map { QItem(track: $0, queued: true) })
        saveState()
    }

    func moveUpNext(from: IndexSet, to: Int) {
        guard queue.indices.contains(index) else { return }
        var up = upNext
        up.move(fromOffsets: from, toOffset: to)
        queue = Array(queue[...index]) + up
        saveState()
    }

    func removeUpNext(at offsets: IndexSet) {
        guard queue.indices.contains(index) else { return }
        var up = upNext
        up.remove(atOffsets: offsets)
        queue = Array(queue[...index]) + up
        saveState()
    }

    func clearUpNext() {
        guard queue.indices.contains(index) else { return }
        queue = Array(queue[...index])
        saveState()
    }

    func removeEverywhere(_ id: String) {
        let wasCurrent = current?.id == id
        let before = queue.prefix(index).filter { $0.track.id == id }.count
        queue.removeAll { $0.track.id == id }
        original.removeAll { $0.id == id }
        index = max(0, index - before)
        if wasCurrent {
            if index >= queue.count { index = max(0, queue.count - 1) }
            load(autoplay: false)
        } else {
            saveState()
        }
    }

    // MARK: Clock

    private func tick() {
        sleepTick()
        if remoteDevice != nil {
            // Between updates from the computer, move the bar along ourselves.
            if isPlaying, clock.duration > 0 { clock.time = min(clock.time + 0.25, clock.duration) }
            return
        }
        guard file != nil, isPlaying else { return }
        let t = position
        clock.time = t
        if let c = current { Library.shared.addListen(c.id, 0.25) }
        if !counted, let c = current, t > min(30, max(clock.duration, 2) * 0.5) {
            counted = true
            Library.shared.countPlay(c.id)
        }
        if Date().timeIntervalSince(lastSave) > 5 { saveState() }
    }

    // MARK: Playing on the computer

    /// The computer is now the one playing: stop the sound here and follow it.
    func enterRemote(_ name: String) {
        if remoteDevice == nil {
            if isPlaying { halt() }
            engine.pause()
            avp.pause()
        }
        remoteDevice = name
        updateNowPlaying()
    }

    /// Back to playing on the phone (the caller starts the song).
    func leaveRemote() {
        guard remoteDevice != nil else { return }
        remoteDevice = nil
        remoteSongID = nil
        isPlaying = false
        // Forget the computer's song so play() doesn't try to open it.
        if current.map({ $0.id.hasPrefix("pc:") }) == true {
            queue = []
            index = 0
            file = nil
            clock.time = 0
            clock.duration = 0
            lyrics = nil
        }
        updateNowPlaying()
    }

    /// What the computer is playing, about once a second.
    func applyRemote(title: String, track: Track, playing: Bool, position: Double, duration: Double) {
        guard remoteDevice != nil else { return }
        var changed = false
        if remoteSongID != track.id {
            remoteSongID = track.id
            gen += 1
            node.stop()
            avp.replaceCurrentItem(with: nil)
            avpTrackID = nil
            file = nil
            queue = [QItem(track: track)]
            index = 0
            lyrics = nil
            artwork = nil
            changed = true
            let id = track.id
            Task {
                let l: [LyricLine]? = id.hasPrefix("pc:")
                    ? await Lyrics.online(title: track.title, artist: track.artist, album: track.album, duration: track.duration)
                    : await Lyrics.load(url: Library.shared.url(for: track), title: track.title, artist: track.artist, album: track.album, duration: track.duration)
                let img = await ArtLoader.load(track)
                guard self.remoteSongID == id else { return }
                self.lyrics = l
                self.artwork = img
                self.updateNowPlaying()
            }
        }
        if isPlaying != playing { isPlaying = playing; changed = true }
        let d = duration > 0 ? duration : track.duration
        if abs(clock.duration - d) > 0.5 { clock.duration = d }
        // Small differences are just network delay; only jump when it really moved.
        if abs(clock.time - position) > 1.5 || !playing { clock.time = position; changed = true }
        if changed { updateNowPlaying() }
    }

    // MARK: Equalizer

    private func setupEQ() {
        for (i, b) in eqUnit.bands.enumerated() {
            b.filterType = i == 0 ? .lowShelf : (i == EQState.bands.count - 1 ? .highShelf : .parametric)
            b.frequency = EQState.bands[i]
            b.bandwidth = 1.25          // ≈ Q 1.1 like desktop
            b.bypass = false
        }
        applyEQ()
    }

    private func applyEQ() {
        let g: [Float] = eq.on ? eq.gains : Array(repeating: 0, count: 10)
        for (i, b) in eqUnit.bands.enumerated() where i < g.count { b.gain = g[i] }
        // Leave headroom when boosting so it doesn't distort.
        let peak: Float = max(0, g.max() ?? 0)
        eqUnit.globalGain = -peak * 0.5
        eqUnit.bypass = !eq.on
    }

    func setEQ(on: Bool) { eq.on = on; eqChanged() }

    func setEQPreset(_ name: String) {
        guard let p = EQState.presets.first(where: { $0.0 == name }) else { return }
        eq.preset = name
        eq.gains = p.1
        eqChanged()
    }

    func setEQBand(_ i: Int, _ v: Float) {
        guard eq.gains.indices.contains(i) else { return }
        eq.gains[i] = v
        eq.preset = "Custom"
        eqChanged()
    }

    private func eqChanged() {
        applyEQ()
        if let d = try? JSONEncoder().encode(eq) { UserDefaults.standard.set(d, forKey: "eq") }
    }

    // MARK: Sleep timer

    func setSleep(minutes: Int) {
        sleep = .at(Date().addingTimeInterval(Double(minutes) * 60))
        sleepTick()
        Library.shared.toast = "Music stops in \(minutes) min"
    }

    func setSleepEndOfSong() {
        sleep = .endOfSong
        sleepTick()
        Library.shared.toast = "Music stops when this song ends"
    }

    func sleepOff() {
        sleep = nil
        node.volume = 1
        avp.volume = 1
        clock.sleepLabel = ""
    }

    private func sleepTick() {
        guard let sleep else { return }
        let rem: Double
        switch sleep {
        case .at(let end):
            rem = end.timeIntervalSinceNow
            if rem <= 0 {
                let was = isPlaying
                sleepOff()
                pause()
                if was { Library.shared.toast = "Music paused. Good night!" }
                return
            }
            let s = Int(rem.rounded(.up))
            let label = s > 60 ? "\(Int((Double(s) / 60).rounded(.up)))m" : "\(s)s"
            if clock.sleepLabel != label { clock.sleepLabel = label }
        case .endOfSong:
            rem = max(0, clock.duration - clock.time)
            if clock.sleepLabel != "Song" { clock.sleepLabel = "Song" }
        }
        // Fade out over the last 10 seconds.
        let v: Float = rem > 0 && rem <= 10 ? Float(max(0.02, rem / 10)) : 1
        node.volume = v
        avp.volume = v
    }

    // MARK: Output (AirPlay / Bluetooth / speaker)

    private func updateOutput() {
        guard let o = AVAudioSession.sharedInstance().currentRoute.outputs.first else {
            outputName = "iPhone"; outputIcon = "iphone"; return
        }
        switch o.portType {
        case .builtInSpeaker, .builtInReceiver:
            outputName = "iPhone"; outputIcon = "iphone"
        case .airPlay:
            outputName = o.portName; outputIcon = "airplayaudio"
        case .headphones, .bluetoothA2DP, .bluetoothHFP, .bluetoothLE:
            outputName = o.portName
            outputIcon = o.portName.localizedCaseInsensitiveContains("airpods") ? "airpods" : "headphones"
        case .carAudio:
            outputName = o.portName; outputIcon = "car.fill"
        default:
            outputName = o.portName; outputIcon = "hifispeaker.fill"
        }
    }

    // MARK: Lock screen / Control Center / AirPods

    private func setupRemote() {
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak self] _ in self?.play(); return .success }
        c.pauseCommand.addTarget { [weak self] _ in self?.pause(); return .success }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in self?.toggle(); return .success }
        c.nextTrackCommand.addTarget { [weak self] _ in self?.next(); return .success }
        c.previousTrackCommand.addTarget { [weak self] _ in self?.previous(); return .success }
        c.changePlaybackPositionCommand.addTarget { [weak self] e in
            guard let e = e as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            self?.seek(e.positionTime)
            return .success
        }
    }

    func updateNowPlaying() {
        guard let t = current else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: t.title,
            MPMediaItemPropertyArtist: t.artist,
            MPMediaItemPropertyAlbumTitle: t.album,
            MPMediaItemPropertyPlaybackDuration: clock.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: clock.time,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]
        if let a = artwork { info[MPMediaItemPropertyArtwork] = Player.makeArtwork(a) }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    /// Built outside the main actor: iOS calls the handler on a background thread.
    nonisolated static func makeArtwork(_ img: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: img.size) { _ in img }
    }

    // MARK: Remember where we were

    func saveState() {
        lastSave = Date()
        let d = UserDefaults.standard
        d.set(queue.map { $0.track.id }, forKey: "q.ids")
        d.set(original.map(\.id), forKey: "q.orig")
        d.set(current?.id, forKey: "q.cur")
        d.set(index, forKey: "q.index")
        d.set(clock.time, forKey: "q.time")
        d.set(shuffle, forKey: "q.shuffle")
        d.set(repeatMode.rawValue, forKey: "q.repeat")
    }

    private func restore() {
        let d = UserDefaults.standard
        let lib = Library.shared
        let ids = d.stringArray(forKey: "q.ids") ?? []
        let orig = d.stringArray(forKey: "q.orig") ?? []
        let cur = d.string(forKey: "q.cur")
        let savedIndex = d.integer(forKey: "q.index")
        let time = d.double(forKey: "q.time")
        shuffle = d.bool(forKey: "q.shuffle")
        repeatMode = RepeatMode(rawValue: d.integer(forKey: "q.repeat")) ?? .off
        queue = ids.compactMap { lib.track($0) }.map { QItem(track: $0) }
        original = orig.compactMap { lib.track($0) }
        guard !queue.isEmpty else { return }
        index = queue.firstIndex { $0.track.id == cur } ?? min(savedIndex, queue.count - 1)
        load(autoplay: false, at: current?.id == cur ? time : 0)
    }
}
