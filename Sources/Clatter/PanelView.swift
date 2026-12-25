import ClatterKit
import SwiftUI

/// The app's controls, shown from the menu bar and in a window.
struct PanelView: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if model.needsAccess { AccessRequest(model: model) }
            VStack(spacing: 2) {
                ForEach(SwitchProfile.all) { profile in
                    SwitchRow(profile: profile, isSelected: profile.id == model.profile.id) { model.select(profile) }
                }
            }
            .padding(.horizontal, -8)
            if !model.voices.isEmpty { voice }
            volume
            Divider()
            footer
        }
        .padding(16)
        .frame(width: 300)
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text("Clatter").font(.headline)
                Text(status).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("Key sounds", isOn: $model.isOn)
                .toggleStyle(.switch)
                .labelsHidden()
        }
    }

    private var status: String {
        if !model.isOn { return "Off" }
        return model.needsAccess ? "Waiting for permission" : "Playing as you type"
    }

    private var voice: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack {
                Text("Voice")
                Spacer()
                Picker("Voice", selection: Binding { model.voice?.id } set: { id in model.select(model.voices.first { $0.id == id }) }) {
                    Text("None").tag(String?.none)
                    Divider()
                    ForEach(model.voices) { Text($0.name).tag(Optional($0.id)) }
                }
                .labelsHidden()
                .fixedSize()
            }
            Text(model.voice?.summary ?? "Someone to answer your keys").font(.caption).foregroundStyle(.secondary)
        }
        .help("Plays along with the key sounds. The voices are AI-generated, with ElevenLabs.")
    }

    private var volume: some View {
        Slider(value: $model.volume, in: 0...1) {
            Text("Volume")
        } minimumValueLabel: {
            Image(systemName: "speaker.fill").accessibilityHidden(true)
        } maximumValueLabel: {
            Image(systemName: "speaker.wave.3.fill").accessibilityHidden(true)
        } onEditingChanged: { isEditing in
            if !isEditing { model.demonstrateVolume() }
        }
        .labelsHidden()
        .foregroundStyle(.secondary)
    }

    private var footer: some View {
        HStack {
            Toggle("Open at login", isOn: Binding { model.opensAtLogin } set: { model.setOpensAtLogin($0) })
                .toggleStyle(.checkbox)
            Spacer()
            Button("Quit") { NSApp.terminate(nil) }
        }
    }
}

private struct SwitchRow: View {
    let profile: SwitchProfile
    let isSelected: Bool
    let select: () -> Void
    /// Written out because the @State shorthand only builds with all of Xcode, not with just its
    /// command line tools.
    private let isHovered = State(initialValue: false)

    var body: some View {
        Button(action: select) {
            HStack(spacing: 10) {
                SwitchIcon(id: profile.id)
                VStack(alignment: .leading, spacing: 1) {
                    Text(profile.name)
                    Text(profile.summary).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if isSelected {
                    Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(.tint)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(.primary.opacity(isSelected ? 0.1 : isHovered.wrappedValue ? 0.05 : 0), in: .rect(cornerRadius: 8))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered.wrappedValue = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityHint("Selects this sound and plays a sample")
    }
}

/// What you'd see looking down at the switch with its keycap off.
private struct SwitchIcon: View {
    let id: String

    var body: some View {
        RoundedRectangle(cornerRadius: 6)
            .fill(color.gradient)
            .frame(width: 28, height: 28)
            .overlay {
                switch id {
                case "topre": Circle().stroke(.white, lineWidth: 3).frame(width: 12, height: 12)
                case "spring": Coil().stroke(.white, style: .init(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                        .frame(width: 11, height: 16)
                default: Image(systemName: "plus").font(.system(size: 14, weight: .heavy)).foregroundStyle(.white)
                }
            }
            .accessibilityHidden(true)
    }

    private var color: Color {
        switch id {
        case "blue": Color(red: 0.16, green: 0.47, blue: 0.87)
        case "brown": Color(red: 0.52, green: 0.34, blue: 0.22)
        case "red": Color(red: 0.82, green: 0.23, blue: 0.21)
        case "thock": Color(red: 0.76, green: 0.62, blue: 0.42)
        case "topre": Color(red: 0.45, green: 0.39, blue: 0.64)
        default: Color(red: 0.38, green: 0.44, blue: 0.48)
        }
    }
}

private struct Coil: Shape {
    func path(in area: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: area.minX, y: area.minY))
            for turn in 1...5 {
                path.addLine(to: CGPoint(x: turn.isMultiple(of: 2) ? area.minX : area.maxX,
                                         y: area.minY + area.height * CGFloat(turn) / 5))
            }
        }
    }
}

private struct AccessRequest: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Let Clatter hear your keys").font(.body.weight(.semibold))
            Text("Turn on Clatter in System Settings, under Input Monitoring. When macOS offers to quit and reopen Clatter, accept.")
            Text("Clatter only uses key presses to play sounds. Nothing you type is saved or sent anywhere.")
                .foregroundStyle(.secondary)
            Button("Open System Settings") { model.askForAccess() }
                .buttonStyle(.borderedProminent)
            if model.hasAskedForAccess {
                Text("Not in the list? Click + there and choose Clatter from Applications.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Already on? Restart Clatter") { model.restart() }
                    .buttonStyle(.link)
                    .font(.caption)
            }
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.06), in: .rect(cornerRadius: 10))
    }
}
