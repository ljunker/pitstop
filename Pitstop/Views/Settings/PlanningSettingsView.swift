import SwiftUI

/// Vorgaben für neue Trips und Stopps. Bestehende Trips bleiben unverändert.
struct PlanningSettingsView: View {
    @Bindable private var settings = AppSettings.shared

    var body: some View {
        Form {
            Section {
                Picker("Modus", selection: $settings.defaultPlanningMode) {
                    ForEach(PlanningMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                Stepper(value: $settings.defaultBufferMinutes, in: 0...240, step: 5) {
                    LabeledContent("Puffer", value: "\(settings.defaultBufferMinutes) min")
                }
            } header: {
                Text("Neue Trips")
            } footer: {
                Text("Der Puffer wird nur bei „Ankunft um …“ vor der Wunsch-Ankunft eingeplant.")
            }

            Section {
                StayDurationPicker(duration: defaultStay)
            } header: {
                Text("Neue Zwischenstopps")
            }

            Section {
                Picker("Erinnern", selection: $settings.reminderLeadMinutes) {
                    ForEach([0, 5, 10, 15, 30, 45, 60], id: \.self) { minutes in
                        Text(minutes == 0 ? "Zur Abfahrt" : "\(minutes) min vorher").tag(minutes)
                    }
                }
            } header: {
                Text("Abfahrtserinnerung")
            } footer: {
                Text("Gilt für Trips, bei denen die Erinnerung eingeschaltet ist. Bei „Ankunft um …“ wird die Abfahrt im Hintergrund mit aktuellem Verkehr neu berechnet.")
            }
        }
        .navigationTitle("Planung")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var defaultStay: Binding<TimeInterval> {
        Binding(
            get: { TimeInterval(settings.defaultStayMinutes * 60) },
            set: { settings.defaultStayMinutes = Int(($0 / 60).rounded()) }
        )
    }
}

#Preview {
    NavigationStack {
        PlanningSettingsView()
    }
}
