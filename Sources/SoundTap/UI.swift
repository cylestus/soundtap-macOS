import AppKit
import SwiftUI
import CoreAudio

@main enum SoundTapApp { static func main() { let app = NSApplication.shared; let delegate = AppDelegate(); app.delegate = delegate; app.setActivationPolicy(.accessory); app.run(); withExtendedLifetime(delegate) {} } }

final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = MixerModel()
    let popover = NSPopover()
    var statusItem: NSStatusItem?
    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem = item
        if let image = NSImage(systemSymbolName: "speaker.wave.3.fill", accessibilityDescription: "SoundTap") { image.isTemplate = true; item.button?.image = image }
        item.button?.target = self
        item.button?.action = #selector(togglePopover(_:))
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: MixerView(model: model))
    }
    @objc func togglePopover(_ sender: Any?) {
        if popover.isShown { popover.performClose(sender) }
        else if let button = statusItem?.button { model.scan(); popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY) }
    }
    func applicationWillTerminate(_ notification: Notification) { model.shutdown() }
}
struct VolumeCapsule: View {
    @Binding var value: Double
    var muted: Bool
    var peak: Double = 0
    var label: String
    var body: some View {
        GeometryReader { proxy in
        ZStack(alignment: .leading) {
            Capsule().fill(Color.primary.opacity(0.10))
            Capsule().fill(Color.primary.opacity(muted ? 0.18 : 0.78)).frame(width: max(0, proxy.size.width * min(max(value / 1.5, 0), 1)))
            Rectangle().fill(Color.primary.opacity(0.24)).frame(width: 1, height: 9).offset(x: max(0, proxy.size.width * 2 / 3 - 0.5))
            Capsule().fill(Color.accentColor.opacity(0.5)).frame(width: proxy.size.width * min(max(peak, 0), 1), height: 2).offset(y: 12)
            Image(systemName: muted || value == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill").font(.system(size: 12, weight: .semibold)).foregroundStyle(value > 0.15 && !muted ? Color(nsColor: .controlBackgroundColor) : Color.primary.opacity(0.7)).padding(.leading, 11)
            }.overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
            .contentShape(Capsule())
            .gesture(DragGesture(minimumDistance: 0).onChanged { event in
            let raw = min(1.5, max(0, Double(event.location.x / max(proxy.size.width, 1)) * 1.5))
            value = abs(raw - 1) < 0.035 ? 1 : raw
        })
        }
        .frame(height: 30)
        .animation(.spring(response: 0.22, dampingFraction: 0.9), value: peak)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue("\(Int(value * 100)) percent")
        .accessibilityAdjustableAction { direction in
        switch direction { case .increment: value = min(1.5, value + 0.05); case .decrement: value = max(0, value - 0.05); @unknown default: break }
    }
}
}
struct MixerView: View {
    @ObservedObject var model: MixerModel
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Sound").font(.system(size: 18, weight: .semibold))
                Spacer()
                Menu {
                    ForEach(model.outputs) { device in
                    Button { model.chooseOutput(device.id) } label: { if device.id == model.output { Label(device.name, systemImage: "checkmark") } else { Text(device.name) } }
                    }
                } label: {
                    HStack(spacing: 5) { Text(model.outputs.first(where: { $0.id == model.output })?.name ?? "Output").lineLimit(1); Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)) }
                    }.menuStyle(.borderlessButton).fixedSize()
            }
            HStack(spacing: 9) {
                Button { withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) { model.masterMuted.toggle() } } label: { Image(systemName: model.masterMuted ? "speaker.slash.fill" : "speaker.wave.3.fill").frame(width: 20) }.buttonStyle(.plain).help("Mute SoundTap")
                VolumeCapsule(value: Binding(get: { model.master }, set: { model.master = $0 }), muted: model.masterMuted, label: "Master volume")
                Text("\(Int(model.master * 100))%").font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary).frame(width: 36, alignment: .trailing)
                }
                if let issue = model.issue {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Audio access", systemImage: "exclamationmark.circle").font(.system(size: 12, weight: .semibold))
                        Text(issue).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Button("Open System Settings") { if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture") { NSWorkspace.shared.open(url) } }.buttonStyle(.link)
                        }.padding(12).frame(maxWidth: .infinity, alignment: .leading).soundTapInset(14)
                }
                HStack { Text("Apps").font(.system(size: 12, weight: .semibold)); Spacer(); Text("Volume").font(.system(size: 11)).foregroundStyle(.secondary) }
                if model.rows.isEmpty {
                Text("No apps playing audio").font(.system(size: 12)).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 180)
                } else {
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(model.rows) { row in
                            AppVolumeRow(model: model, row: row)
                            if row.id != model.rows.last?.id { Divider().padding(.horizontal, 12) }
                            }
                        }.soundTapInset(16).overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5))
                    }.frame(height: min(270, max(90, CGFloat(model.rows.count) * 90)))
                }
                Divider()
                HStack(spacing: 12) {
                    Button { model.refresh() } label: { Image(systemName: "arrow.clockwise") }.help("Refresh")
                    Toggle("Launch at Login", isOn: Binding(get: { model.login }, set: { model.setLogin($0) })).toggleStyle(.switch).controlSize(.mini).font(.system(size: 11))
                    Spacer(minLength: 4)
                    Button("Quit") { NSApp.terminate(nil) }
                }.buttonStyle(.plain).foregroundStyle(.secondary)
        }.padding(16).frame(width: 350).animation(.spring(response: 0.3, dampingFraction: 0.9), value: model.rows.map(\.id))
    }
}
struct AppVolumeRow: View {
    @ObservedObject var model: MixerModel
    let row: AppRow
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: row.path)).resizable().interpolation(.high).frame(width: 28, height: 28).clipShape(RoundedRectangle(cornerRadius: 6))
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                    if !row.playing { Text("Paused").font(.system(size: 10)).foregroundStyle(.secondary) }
                    else if !row.ready { Text("Connecting").font(.system(size: 10)).foregroundStyle(.secondary) }
                }
                Spacer()
                Button { model.togglePin(row.id) } label: { Image(systemName: row.pinned ? "pin.fill" : "pin").frame(width: 20, height: 20) }.buttonStyle(.plain).opacity(row.pinned ? 1 : 0.65).help(row.pinned ? "Unpin" : "Pin")
                Text("\(Int(row.volume * 100))%").font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary).frame(width: 36, alignment: .trailing)
                }
                HStack(spacing: 9) {
                    Button { withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) { model.toggleMute(row.id) } } label: { Image(systemName: row.muted ? "speaker.slash.fill" : "speaker.wave.2.fill").frame(width: 20) }.buttonStyle(.plain).help(row.muted ? "Unmute" : "Mute")
                    VolumeCapsule(value: Binding(get: { model.rows.first(where: { $0.id == row.id })?.volume ?? row.volume }, set: { model.setVolume(row.id, $0) }), muted: row.muted, peak: row.peak, label: "\(row.name) volume")
                    }
                    }.padding(12).opacity(row.playing ? 1 : 0.65).onHover { active in if active { model.hoveredID = row.id } else if model.hoveredID == row.id { model.hoveredID = nil } }.animation(.spring(response: 0.25, dampingFraction: 0.85), value: model.hoveredID)
                    }
                    }
                    
                    extension View { @ViewBuilder func soundTapInset(_ radius: CGFloat) -> some View { if #available(macOS 26.0, *) { self.glassEffect(.regular, in: RoundedRectangle(cornerRadius: radius)) } else { self.background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: radius)) } } }