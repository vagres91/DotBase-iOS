import Foundation
import AVFoundation
import MediaPlayer
import UIKit

/// Playback position lives in its own object so lists don't redraw four times a second.
@MainActor
final class Clock: ObservableObject {
    @Published var time: Double = 0
    @Published var duration: Double = 0
}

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
    @Published var showFull = false
    let clock = Clock()

    var current: Track? { queue.indices.contains(index) ? queue[index].track : nil }
    var upNext: [QItem] { queue.indices.contains(index) ? Array(queue[(index + 1)...]) : [] }

    private var original: [Track] = []
    private let avp = AVPlayer()
    private var timeObserver: Any?
    private var observers: [NSObjectProtocol] = []
    private var counted = false
    private var artwork: UIImage?
    private var lastSave = Date.distantPast
    /// After a seek the player still reports the old time for a moment; ignore ticks until then.
    private var seekUntil = Date.distantPast

    private init() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        timeObserver = avp.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: .main) { [weak self] t in
            let s = t.seconds
            MainActor.assumeIsolated { self?.tick(s) }
        }
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] n in
            let item = n.object as AnyObject?
            MainActor.assumeIsolated {
                guard let self, item === self.avp.currentItem else { return }
                self.ended()
            }
        })
        observers.append(nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
            let typeRaw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let optRaw = n.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt
            MainActor.assumeIsolated {
                guard let self, let typeRaw, let type = AVAudioSession.InterruptionType(rawValue: typeRaw) else { return }
                if type == .began {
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
            }
        })
        setupRemote()
        restore()
    }

    // MARK: Start playing

    /// shuffled: nil keeps the current shuffle setting.
    func play(_ list: [Track], start: Int = 0, shuffled: Bool? = nil) {
        guard !list.isEmpty else { return }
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
        guard let t = current else {
            avp.replaceCurrentItem(with: nil)
            isPlaying = false
            clock.time = 0
            clock.duration = 0
            lyrics = nil
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            saveState()
            return
        }
        let url = Library.shared.url(for: t)
        avp.replaceCurrentItem(with: AVPlayerItem(url: url))
        clock.duration = t.duration
        clock.time = start
        counted = false
        if start > 0 { avp.seek(to: CMTime(seconds: start, preferredTimescale: 600)) }
        if autoplay {
            try? AVAudioSession.sharedInstance().setActive(true)
            avp.play()
        }
        isPlaying = autoplay
        lyrics = nil
        artwork = nil
        let id = t.id
        Task {
            let l = await Lyrics.load(url: url)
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
        guard current != nil else { return }
        if avp.currentItem == nil { load(autoplay: true, at: clock.time); return }
        try? AVAudioSession.sharedInstance().setActive(true)
        avp.play()
        isPlaying = true
        updateNowPlaying()
    }

    func pause() {
        avp.pause()
        isPlaying = false
        updateNowPlaying()
        saveState()
    }

    func toggle() { isPlaying ? pause() : play() }

    func next() { advance(user: true) }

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
        if repeatMode == .one {
            seek(0)
            avp.play()
            counted = false
        } else {
            advance(user: false)
        }
    }

    func seek(_ s: Double) {
        let d = clock.duration
        let v = max(0, d > 0 ? min(s, d - 0.2) : s)
        clock.time = v
        seekUntil = Date().addingTimeInterval(0.6)
        avp.seek(to: CMTime(seconds: v, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in self?.seekUntil = .distantPast }
        }
        updateNowPlaying()
    }

    func toggleShuffle() {
        shuffle.toggle()
        defer { saveState() }
        guard queue.indices.contains(index) else { return }
        if shuffle {
            var rest = queue
            let cur = rest.remove(at: index)
            rest.shuffle()
            queue = [cur] + rest
            index = 0
        } else if !original.isEmpty, let cur = current {
            let items = original.map { QItem(track: $0) }
            if let i = items.firstIndex(where: { $0.track.id == cur.id }) {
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
        index = i
        load(autoplay: true)
    }

    func playNext(_ tracks: [Track]) {
        guard current != nil else { play(tracks, start: 0, shuffled: false); return }
        queue.insert(contentsOf: tracks.map { QItem(track: $0) }, at: index + 1)
        saveState()
    }

    func addToQueue(_ tracks: [Track]) {
        guard current != nil else { play(tracks, start: 0, shuffled: false); return }
        queue.append(contentsOf: tracks.map { QItem(track: $0) })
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

    private func tick(_ t: Double) {
        guard t.isFinite, avp.currentItem != nil, Date() >= seekUntil else { return }
        clock.time = t
        if let d = avp.currentItem?.duration.seconds, d.isFinite, d > 0, abs(d - clock.duration) > 0.5 {
            clock.duration = d
        }
        if !counted, isPlaying, let c = current, t > min(30, max(clock.duration, 2) * 0.5) {
            counted = true
            Library.shared.countPlay(c.id)
        }
        if isPlaying && Date().timeIntervalSince(lastSave) > 5 { saveState() }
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
