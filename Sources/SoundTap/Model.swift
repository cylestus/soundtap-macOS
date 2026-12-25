import AppKit
import Combine
import CoreAudio
import Foundation
import ServiceManagement
struct AppRow: Identifiable {
    let id: String; var name: String; var path: String
    var volume: Double; var muted = false; var pinned = false; var playing = false; var ready = false; var peak: Double = 0
}
final class MixerModel: ObservableObject {
    @Published var hoveredID: String?
    @Published var rows: [AppRow] = []
    @Published var outputs: [OutputDevice] = []
    @Published var output: AudioObjectID = 0
    @Published var master: Double = 1
    @Published var masterMuted = false
    @Published var issue: String?
    @Published var login = SMAppService.mainApp.status == .enabled
    private var sessions: [String: TapSession] = [:]
    private var failed = Set<String>()
    private var timer: Timer?
    private var count = 0
    private let defaults = UserDefaults.standard
    init() {
        scan()
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in self?.tick() }
    }
    func refresh() { failed.removeAll(); issue = nil; scan() }
    func scan() {
        outputs = outputDevices()
        let nextOutput = defaultOutput()
        if output != nextOutput { sessions.removeAll(); failed.removeAll(); output = nextOutput }
        let apps = playingApps(); let active = Set(apps.map(\.id))
        for id in Array(sessions.keys) where !active.contains(id) { sessions.removeValue(forKey: id) }
        let pins = defaults.dictionary(forKey: "pins") as? [String: String] ?? [:]
        var next: [AppRow] = []
        for app in apps {
            if let existing = sessions[app.id], existing.processes != app.processes { sessions.removeValue(forKey: app.id); failed.remove(app.id) }
            if sessions[app.id] == nil && !failed.contains(app.id) && output != 0 {
                do { sessions[app.id] = try TapSession(processes: app.processes, output: output) }
                catch { failed.insert(app.id); issue = error.localizedDescription }
            }
            var row = rows.first(where: { $0.id == app.id }) ?? makeRow(id: app.id, name: app.name, path: app.path)
            row.name = app.name; row.path = app.path; row.playing = true; row.pinned = pins[app.id] != nil; row.ready = sessions[app.id]?.active ?? false
            next.append(row)
        }
        for (id, path) in pins where !active.contains(id) {
            let name = (Bundle(path: path)?.object(forInfoDictionaryKey: "CFBundleName") as? String) ?? URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
            var row = rows.first(where: { $0.id == id }) ?? makeRow(id: id, name: name, path: path)
            row.playing = false; row.ready = false; row.pinned = true; row.peak = 0; next.append(row)
        }
        rows = next.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
    private func makeRow(id: String, name: String, path: String) -> AppRow {
        let key = "volume." + id
        let value = defaults.object(forKey: key) == nil ? 1.0 : defaults.double(forKey: key)
        return AppRow(id: id, name: name, path: path, volume: min(1.5, max(0, value)))
    }
    private func tick() {
        count += 1; if count % 10 == 0 { scan() }
        for i in rows.indices {
            let id = rows[i].id
            guard let session = sessions[id] else { continue }
            let gain = rows[i].muted || masterMuted ? 0 : Float(rows[i].volume * master)
            do {
                let peak = try session.poll(gain: gain)
                rows[i].peak = Double(min(1, peak)); rows[i].ready = session.active
                if !session.active && session.waitingTicks == 50 { issue = "Waiting for audio or System Audio Recording access. Original audio remains unchanged." }
            } catch { sessions.removeValue(forKey: id); failed.insert(id); rows[i].ready = false; issue = error.localizedDescription }
        }
    }
    func setVolume(_ id: String, _ value: Double) {
        guard let i = rows.firstIndex(where: { $0.id == id }) else { return }
        rows[i].volume = min(1.5, max(0, value)); defaults.set(rows[i].volume, forKey: "volume." + id)
    }
    func toggleMute(_ id: String) { if let i = rows.firstIndex(where: { $0.id == id }) { rows[i].muted.toggle() } }
    func togglePin(_ id: String) {
        guard let i = rows.firstIndex(where: { $0.id == id }) else { return }
        var pins = defaults.dictionary(forKey: "pins") as? [String: String] ?? [:]
        if pins[id] == nil { pins[id] = rows[i].path } else { pins.removeValue(forKey: id) }
        defaults.set(pins, forKey: "pins"); scan()
    }
    func chooseOutput(_ id: AudioObjectID) {
        let status = selectOutput(id)
        if status != noErr { issue = "Could not select output (\(status))." } else { scan() }
    }
    func setLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch { issue = error.localizedDescription }
        login = SMAppService.mainApp.status == .enabled
    }
    func shutdown() { timer?.invalidate(); sessions.removeAll() }
}
