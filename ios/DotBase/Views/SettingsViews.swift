import SwiftUI
import AVKit

// MARK: - Settings (gear on Home)

struct SettingsView: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var lib: Library
    @Environment(\.dismiss) private var dismiss
    @AppStorage("theme") private var theme = AppTheme.dark.rawValue
    @AppStorage("keepAwake") private var keepAwake = true
    @ObservedObject private var link = ComputerLink.shared

    var body: some View {
        NavigationStack {
            List {
                Section("Appearance") {
                    Picker("Appearance", selection: $theme) {
                        ForEach(AppTheme.allCases) { Text($0.rawValue).tag($0.rawValue) }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Theme.panel)
                }
                Section("Playback") {
                    NavigationLink { SoundPanel() } label: {
                        row("slider.vertical.3", "Equalizer", player.eq.on ? player.eq.preset : "Off")
                    }
                    NavigationLink { SleepPanel(clock: player.clock) } label: {
                        row("moon.fill", "Sleep timer", player.sleep == nil ? "Off" : "On")
                    }
                    Toggle(isOn: $keepAwake) {
                        row("sun.max.fill", "Keep screen on", "")
                    }
                    .tint(Theme.accent)
                }
                .listRowBackground(Theme.panel)
                Section("Library") {
                    NavigationLink { DuplicatesView() } label: {
                        row("square.on.square", "Duplicates", lib.dupeExtra > 0 ? "\(lib.dupeExtra)" : "None")
                    }
                }
                .listRowBackground(Theme.panel)
                Section("Computer") {
                    NavigationLink { ComputerView() } label: {
                        row("laptopcomputer", "DotBase on your computer", link.state == .on ? "Connected" : "")
                    }
                    if !link.password.isEmpty {
                        HStack {
                            row("person.crop.circle", "Account", link.account)
                            Button("Sign out", role: .destructive) { link.signOut() }
                                .font(.dm(14, .semibold))
                                .buttonStyle(.borderless)
                        }
                    }
                }
                .listRowBackground(Theme.panel)
                Section {
                    HStack {
                        Text("DB Music")
                        Spacer()
                        Text(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                            .foregroundStyle(Theme.muted)
                    }
                    .listRowBackground(Theme.panel)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.bg)
            .font(.dm(.body))
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .themed()
    }

    private func row(_ icon: String, _ title: String, _ value: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .frame(width: 28)
            Text(title).foregroundStyle(Theme.text)
            Spacer()
            Text(value).foregroundStyle(Theme.muted)
        }
    }
}

// MARK: - Equalizer

struct SoundSheet: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            SoundPanel()
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.large])
        .themed()
    }
}

/// Same 10 bands and presets as the desktop "Sound" window.
struct SoundPanel: View {
    @EnvironmentObject var player: Player

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Equalizer").font(.dm(20, .bold)).foregroundStyle(Theme.text)
                        Text(player.air ? "Not applied while playing over AirPlay." : "Applies to all your music.")
                            .font(.dm(13)).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(get: { player.eq.on }, set: { v in Haptic.tap(); player.setEQ(on: v) }))
                        .labelsHidden()
                        .tint(Theme.accent)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(EQState.presets.map { $0.0 }, id: \.self) { name in
                            let on = player.eq.preset == name
                            Button {
                                Haptic.tick()
                                player.setEQPreset(name)
                                if !player.eq.on { player.setEQ(on: true) }
                            } label: {
                                Text(name)
                                    .font(.dm(13.5, .semibold))
                                    .foregroundStyle(on ? Color.white : Theme.text)
                                    .padding(.horizontal, 14)
                                    .frame(height: 34)
                                    .background(on ? Theme.accent : Theme.panel2, in: Capsule())
                                    .overlay(Capsule().stroke(Theme.line2, lineWidth: on ? 0 : 1))
                            }
                            .buttonStyle(PressScale(scale: 0.94))
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .padding(.horizontal, -16)

                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(0..<10, id: \.self) { i in
                        EQBand(index: i)
                    }
                }
                .frame(height: 250)
                .padding(.vertical, 12)
                .padding(.horizontal, 6)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.line))
                .opacity(player.eq.on ? 1 : 0.45)
                .animation(.easeOut(duration: 0.2), value: player.eq.on)

                Button {
                    Haptic.tap()
                    player.setEQPreset("Flat")
                } label: {
                    Text("Reset")
                        .font(.dm(14, .bold))
                        .foregroundStyle(Theme.text)
                        .frame(maxWidth: .infinity)
                        .frame(height: 42)
                        .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(PressScale(scale: 0.97))
            }
            .padding(16)
        }
        .background(Theme.bg)
        .navigationTitle("Sound")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct EQBand: View {
    @EnvironmentObject var player: Player
    let index: Int

    var body: some View {
        let g: Float = player.eq.gains.indices.contains(index) ? player.eq.gains[index] : 0
        let f: Float = EQState.bands[index]
        VStack(spacing: 6) {
            Text(g == 0 ? "0" : String(format: "%+.0f", Double(g)))
                .font(.dm(10.5, .semibold).monospacedDigit())
                .foregroundStyle(g == 0 ? Theme.dim : Theme.text)
            EQSlider(value: g) { v in player.setEQBand(index, v) }
            Text(f >= 1000 ? "\(Int(f / 1000))k" : "\(Int(f))")
                .font(.dm(10.5, .medium))
                .foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Vertical −12…+12 dB slider.
private struct EQSlider: View {
    let value: Float
    let onChange: (Float) -> Void
    @State private var dragging = false

    var body: some View {
        GeometryReader { g in
            let h: CGFloat = max(g.size.height, 1)
            let mid: CGFloat = h / 2
            let y: CGFloat = mid - CGFloat(value / 12) * mid
            ZStack(alignment: .top) {
                Capsule().fill(Theme.line2).frame(width: 4)
                Rectangle().fill(Theme.dim).frame(width: 10, height: 1).offset(y: mid)
                Capsule()
                    .fill(Theme.accent)
                    .frame(width: 4, height: abs(y - mid))
                    .offset(y: min(y, mid))
                Circle()
                    .fill(Theme.text)
                    .frame(width: dragging ? 22 : 18, height: dragging ? 22 : 18)
                    .shadow(color: Color.black.a(0.3), radius: 4, y: 2)
                    .offset(y: y - (dragging ? 11 : 9))
            }
            .frame(width: g.size.width, height: h)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        if !dragging { dragging = true; Haptic.tick() }
                        let r: CGFloat = (mid - min(max(v.location.y, 0), h)) / mid
                        let db: Float = (Float(r) * 12 * 2).rounded() / 2
                        if db != value {
                            if db == 0 { Haptic.tick() }
                            onChange(db)
                        }
                    }
                    .onEnded { _ in dragging = false }
            )
            .animation(.spring(response: 0.2, dampingFraction: 0.7), value: dragging)
        }
    }
}

// MARK: - Sleep timer

struct SleepSheet: View {
    @EnvironmentObject var player: Player
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            SleepPanel(clock: player.clock, onPick: { dismiss() })
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .themed()
    }
}

struct SleepPanel: View {
    @ObservedObject var clock: Clock
    @EnvironmentObject var player: Player
    var onPick: (() -> Void)? = nil

    private static let minutes: [Int] = [15, 30, 45, 60, 90]
    private static let labels: [String] = ["15 minutes", "30 minutes", "45 minutes", "1 hour", "1.5 hours"]

    var body: some View {
        List {
            Section {
                ForEach(0..<SleepPanel.minutes.count, id: \.self) { i in
                    Button {
                        Haptic.tap()
                        player.setSleep(minutes: SleepPanel.minutes[i])
                        onPick?()
                    } label: {
                        Label(SleepPanel.labels[i], systemImage: "moon.fill").foregroundStyle(Theme.text)
                    }
                }
                Button {
                    Haptic.tap()
                    player.setSleepEndOfSong()
                    onPick?()
                } label: {
                    Label("End of this song", systemImage: "music.note").foregroundStyle(Theme.text)
                }
            } header: {
                Text(status)
            } footer: {
                Text("The music fades out and pauses.")
            }
            .listRowBackground(Theme.panel)
            if player.sleep != nil {
                Section {
                    Button(role: .destructive) {
                        Haptic.tap()
                        player.sleepOff()
                        Library.shared.toast = "Sleep timer off"
                        onPick?()
                    } label: { Text("Turn off") }
                }
                .listRowBackground(Theme.panel)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.bg)
        .tint(Theme.accent)
        .navigationTitle("Sleep timer")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var status: String {
        guard let s = player.sleep else { return "Off" }
        switch s {
        case .endOfSong: return "Active · stops at the end of this song"
        case .at: return "Active · \(clock.sleepLabel) left"
        }
    }
}

/// Moon in the full player's top bar, with the time left next to it (desktop fp-panel-btn).
struct SleepButton: View {
    @ObservedObject var clock: Clock
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button {
            Haptic.tap()
            action()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: on ? "moon.fill" : "moon")
                    .font(.system(size: 16, weight: .semibold))
                if on && !clock.sleepLabel.isEmpty {
                    Text(clock.sleepLabel)
                        .font(.dm(11.5, .bold).monospacedDigit())
                        .transition(.opacity)
                }
            }
            .foregroundStyle(on ? Theme.accent : Theme.fg)
            .frame(minWidth: 36, minHeight: 44)
        }
        .buttonStyle(PressScale())
    }
}

// MARK: - Devices (this iPhone / the computer), like Spotify Connect

/// Bottom of the full player: where the music plays. With a computer set up it opens the
/// device list; otherwise it is the AirPlay / Bluetooth picker.
struct DevicePill: View {
    @EnvironmentObject var player: Player
    @ObservedObject private var link = ComputerLink.shared
    @State private var sheet = false

    var body: some View {
        if let d = player.remoteDevice {
            Button { Haptic.tap(); sheet = true } label: { pill("laptopcomputer", d, accent: true) }
                .buttonStyle(PressScale(scale: 0.95))
                .sheet(isPresented: $sheet) { DevicesSheet().environmentObject(player) }
        } else if link.hasSaved {
            Button { Haptic.tap(); sheet = true } label: {
                pill(player.outputIcon, player.outputName, accent: player.outputName != "iPhone")
            }
            .buttonStyle(PressScale(scale: 0.95))
            .sheet(isPresented: $sheet) { DevicesSheet().environmentObject(player) }
        } else {
            OutputPill(name: player.outputName, icon: player.outputIcon)
        }
    }

    private func pill(_ icon: String, _ name: String, accent: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 13, weight: .semibold))
            Text(name).font(.dm(12.5, .semibold)).lineLimit(1)
        }
        .foregroundStyle(accent ? Theme.accent : Theme.fg.a(0.8))
        .padding(.horizontal, 12)
        .frame(maxWidth: 170)
        .frame(height: 32)
        .background(Theme.fg.a(0.1), in: Capsule())
        .frame(height: 44)
    }
}

struct DevicesSheet: View {
    @EnvironmentObject var player: Player
    @ObservedObject private var link = ComputerLink.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    device("iphone", "This iPhone", player.remoteDevice == nil ? player.outputName : "", on: player.remoteDevice == nil) {
                        if player.remoteDevice != nil { Task { await link.playHere() } }
                    }
                    device("laptopcomputer", link.name,
                           link.state == .on ? "DotBase · same Wi-Fi" : "Tap to connect", on: player.remoteDevice != nil) {
                        if player.remoteDevice == nil { Task { await link.playOnComputer() } }
                    }
                    ForEach(link.tvs) { tv in
                        device("tv", tv.name, tv.active ? "\(tv.playing ? "Playing" : "Paused") · \(tv.title)" : "DB Music · ready",
                               on: tv.playing) {
                            Task { await link.playOnTV(tv) }
                        }
                    }
                } header: {
                    Text("Play on")
                } footer: {
                    Text("The music moves from the same second. Both show the song and the progress bar. A TV shows up here while DB Music is open on it.")
                }
                .listRowBackground(Theme.panel)
                Section {
                    HStack {
                        Label("AirPlay & Bluetooth", systemImage: "airplayaudio").foregroundStyle(Theme.text)
                        Spacer()
                        Text(player.outputName).foregroundStyle(Theme.muted)
                    }
                    .overlay(RoutePicker(invisible: true))
                } footer: {
                    Text("Speakers, TVs and headphones for this iPhone.")
                }
                .listRowBackground(Theme.panel)
            }
            .scrollContentBackground(.hidden)
            .background(Theme.bg)
            .navigationTitle("Devices")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium])
        .themed()
        .task { await link.connectIfSaved() }
    }

    private func device(_ icon: String, _ title: String, _ sub: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Haptic.tap(.medium)
            action()
            dismiss()
        } label: {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(on ? Theme.accent : Theme.text)
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.dm(15.5, .semibold)).foregroundStyle(on ? Theme.accent : Theme.text)
                    if !sub.isEmpty { Text(sub).font(.dm(12.5)).foregroundStyle(Theme.muted) }
                }
                Spacer()
                if on {
                    NowBars(active: player.isPlaying)
                }
            }
            .padding(.vertical, 4)
        }
    }
}

// MARK: - Output (AirPlay / Bluetooth)

/// Where the sound goes ("iPhone", "AirPods Pro", a TV…). Tap to pick another output.
struct OutputPill: View {
    let name: String
    let icon: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 13, weight: .semibold))
            Text(name).font(.dm(12.5, .semibold)).lineLimit(1)
        }
        .foregroundStyle(name == "iPhone" ? Theme.fg.a(0.8) : Theme.accent)
        .padding(.horizontal, 12)
        .frame(maxWidth: 170)
        .frame(height: 32)
        .background(Theme.fg.a(0.1), in: Capsule())
        // The real system button sits on top (invisible) so the whole pill opens the picker.
        .overlay(RoutePicker(invisible: true))
        .frame(height: 44)
    }
}
