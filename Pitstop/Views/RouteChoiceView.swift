import SwiftUI

/// Listet die Routenvorschläge einer Etappe; die gewählte Route wird auf der Karte hervorgehoben.
struct RouteChoiceView: View {
    let options: [RouteOption]
    @Binding var selection: RouteOption.ID?
    let destinationName: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Route nach \(destinationName)")
                .font(.headline)
            ForEach(options) { option in
                Button {
                    selection = option.id
                } label: {
                    RouteOptionRow(
                        option: option,
                        fastestTime: options.first?.travelTime ?? option.travelTime,
                        isSelected: option.id == selection
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }
}

private struct RouteOptionRow: View {
    let option: RouteOption
    let fastestTime: TimeInterval
    let isSelected: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                .font(.title3)

            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(DurationFormatting.string(from: option.travelTime))
                        .font(.title3.bold())
                    if let extra = extraTime {
                        Text("+\(DurationFormatting.string(from: extra))")
                            .font(.subheadline)
                            .foregroundStyle(.orange)
                    } else {
                        Text("Schnellste")
                            .font(.subheadline)
                            .foregroundStyle(.green)
                    }
                }
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                ForEach(option.advisoryNotices, id: \.self) { notice in
                    Label(notice, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 2) {
                Text("Ankunft")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(Date.now.addingTimeInterval(option.travelTime), style: .time)
                    .font(.subheadline.monospacedDigit())
            }
        }
        .padding(12)
        .background(isSelected ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.08), in: .rect(cornerRadius: 12))
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// Mehrzeit gegenüber der schnellsten Route; `nil` für die schnellste selbst (unter einer Minute).
    private var extraTime: TimeInterval? {
        let extra = option.travelTime - fastestTime
        return extra >= 60 ? extra : nil
    }

    private var subtitle: String {
        var parts = [DistanceFormatting.string(fromMeters: option.distance)]
        if !option.name.isEmpty { parts.append("über \(option.name)") }
        if option.hasTolls { parts.append("Maut") }
        return parts.joined(separator: " · ")
    }
}
