import SwiftUI

struct ScheduleTimelineView: View {
    let schedule: TripSchedule

    var body: some View {
        List {
            Section {
                ScheduleSummaryView(schedule: schedule)
            }

            Section("Ablauf") {
                ForEach(schedule.entries) { entry in
                    TimelineStopRow(
                        entry: entry,
                        role: StopRole(index: entry.index, count: schedule.entries.count),
                        showsDay: spansMultipleDays
                    )
                    if let leg = schedule.legs.first(where: { $0.fromIndex == entry.index }) {
                        TimelineLegRow(leg: leg)
                    }
                }
            }
        }
        .navigationTitle("Zeitplan")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var spansMultipleDays: Bool {
        guard let start = schedule.startDeparture, let end = schedule.finalArrival else { return false }
        return !Calendar.current.isDate(start, inSameDayAs: end)
    }
}

/// Kompakte Übersicht: Abfahrt, Ankunft, Fahrzeit, Strecke und ggf. Abgleich mit der Wunsch-Ankunft.
struct ScheduleSummaryView: View {
    let schedule: TripSchedule

    var body: some View {
        if let start = schedule.startDeparture {
            LabeledContent("Abfahrt", value: start.formatted(date: .abbreviated, time: .shortened))
        }
        if let end = schedule.finalArrival {
            LabeledContent("Ankunft", value: end.formatted(date: .abbreviated, time: .shortened))
        }
        LabeledContent("Fahrzeit", value: DurationFormatting.string(from: schedule.totalDriveTime))
        if let total = schedule.totalDuration, total > schedule.totalDriveTime {
            LabeledContent("Gesamtdauer mit Pausen", value: DurationFormatting.string(from: total))
        }
        LabeledContent("Strecke", value: DistanceFormatting.string(fromMeters: schedule.totalDistance))

        if let target = schedule.targetArrival {
            LabeledContent("Wunsch-Ankunft", value: target.formatted(date: .omitted, time: .shortened))
            if schedule.buffer > 0 {
                LabeledContent("Puffer", value: DurationFormatting.string(from: schedule.buffer))
            }
            if let deviation = schedule.arrivalDeviation, deviation > 60 {
                Label(
                    "Voraussichtlich \(DurationFormatting.string(from: deviation)) nach der Wunschzeit",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .foregroundStyle(.orange)
            }
        }
    }
}

private struct TimelineStopRow: View {
    let entry: ScheduleEntry
    let role: StopRole
    let showsDay: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: role.symbol)
                .font(.title2)
                .foregroundStyle(role.tint)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 4) {
                Text(entry.waypoint.name)
                    .font(.headline)
                if let arrival = entry.arrival {
                    timeLine("Ankunft", arrival, symbol: "arrow.down.to.line")
                }
                if role == .waypoint {
                    Label("Aufenthalt \(DurationFormatting.string(from: entry.stay))", systemImage: "hourglass")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if let departure = entry.departure {
                    timeLine("Abfahrt", departure, symbol: "arrow.up.to.line")
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func timeLine(_ title: String, _ date: Date, symbol: String) -> some View {
        Label {
            Text("\(title) ") + Text(format(date)).monospacedDigit().bold()
        } icon: {
            Image(systemName: symbol)
        }
        .font(.subheadline)
    }

    private func format(_ date: Date) -> String {
        showsDay
            ? date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
            : date.formatted(date: .omitted, time: .shortened)
    }
}

private struct TimelineLegRow: View {
    let leg: ScheduleLeg

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "car.fill")
                .foregroundStyle(.blue)
                .frame(width: 28)
            Text("\(DurationFormatting.string(from: leg.travelTime)) · \(DistanceFormatting.string(fromMeters: leg.distance))")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .listRowBackground(Color.blue.opacity(0.06))
    }
}
