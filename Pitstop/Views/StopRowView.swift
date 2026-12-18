import SwiftUI

struct StopRowView: View {
    @Bindable var stop: Stop
    let role: StopRole
    var isFavorite = false
    /// Tippen auf Name und Adresse, z. B. um den Ort zu ändern.
    var onSelect: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Eigener Button statt der ganzen Zeile, damit der Aufenthalts-Picker bedienbar bleibt.
            Button {
                onSelect?()
            } label: {
                place
            }
            .buttonStyle(.plain)
            .disabled(onSelect == nil)
            .accessibilityHint(onSelect == nil ? "" : "Ort ändern")
            if role == .waypoint {
                StayDurationPicker(duration: $stop.stayDuration)
                    .padding(.leading, 36)
            }
        }
    }

    private var place: some View {
        HStack(spacing: 12) {
            Image(systemName: role.symbol)
                .foregroundStyle(role.tint)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(stop.name)
                        .font(.body)
                    if isFavorite {
                        Image(systemName: "star.fill")
                            .font(.caption)
                            .foregroundStyle(.yellow)
                            .accessibilityLabel("Favorit")
                    }
                }
                Text(role.title + (stop.subtitle.isEmpty ? "" : " · \(stop.subtitle)"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .contentShape(.rect)
    }
}

enum StopRole: Equatable {
    case start, waypoint, destination

    init(index: Int, count: Int) {
        if index == 0 {
            self = .start
        } else if index == count - 1 {
            self = .destination
        } else {
            self = .waypoint
        }
    }

    var title: String {
        switch self {
        case .start: "Start"
        case .waypoint: "Zwischenstopp"
        case .destination: "Ziel"
        }
    }

    var symbol: String {
        switch self {
        case .start: "circle.circle.fill"
        case .waypoint: "mappin.circle.fill"
        case .destination: "flag.checkered.circle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .start: .green
        case .waypoint: .orange
        case .destination: .red
        }
    }
}

struct StayDurationPicker: View {
    @Binding var duration: TimeInterval

    private static let presetMinutes = [0, 5, 10, 15, 20, 30, 45, 60, 90, 120, 150, 180, 240, 300, 360, 480]

    var body: some View {
        Picker(selection: minutes) {
            ForEach(options, id: \.self) { value in
                Text(DurationFormatting.string(from: TimeInterval(value * 60), zeroText: "Kein Aufenthalt"))
                    .tag(value)
            }
        } label: {
            Label("Aufenthalt", systemImage: "hourglass")
                .font(.subheadline)
        }
        .pickerStyle(.menu)
    }

    private var minutes: Binding<Int> {
        Binding(
            get: { Int((duration / 60).rounded()) },
            set: { duration = TimeInterval($0 * 60) }
        )
    }

    /// Enthält auch einen ggf. gespeicherten Wert außerhalb der Vorgaben.
    private var options: [Int] {
        let current = minutes.wrappedValue
        return Self.presetMinutes.contains(current)
            ? Self.presetMinutes
            : (Self.presetMinutes + [current]).sorted()
    }
}
