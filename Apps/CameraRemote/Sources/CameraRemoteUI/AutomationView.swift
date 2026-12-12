import CameraKit
import SwiftUI

/// Intervalometer / time-lapse, exposure bracketing and bulb timer.
struct AutomationView: View {
    @Bindable var model: SessionModel
    @Environment(\.dismiss) private var dismiss
    @State private var bulbSeconds: Double = 30

    var body: some View {
        NavigationStack {
            Form {
                if let status = model.automationStatus {
                    Section {
                        HStack {
                            Text(status)
                            Spacer()
                            if model.isAutomationRunning {
                                Button("Stop", role: .destructive) { model.stopAutomation() }
                            }
                        }
                    }
                }

                Section {
                    Stepper(value: $model.intervalometer.shotCount, in: 0...9999) {
                        LabeledContent(
                            "Shots",
                            value: model.intervalometer.shotCount == 0 ? "Until stopped" : "\(model.intervalometer.shotCount)"
                        )
                    }
                    Stepper(value: $model.intervalometer.interval, in: 1...3600, step: 1) {
                        LabeledContent("Every", value: Self.duration(model.intervalometer.interval))
                    }
                    Stepper(value: $model.intervalometer.startDelay, in: 0...3600, step: 5) {
                        LabeledContent("Start after", value: Self.duration(model.intervalometer.startDelay))
                    }
                    if model.capabilities.contains(.bulb) {
                        Stepper(value: $model.intervalometer.bulbSeconds, in: 0...3600, step: 1) {
                            LabeledContent(
                                "Bulb exposure",
                                value: model.intervalometer.bulbSeconds == 0 ? "Off" : Self.duration(model.intervalometer.bulbSeconds)
                            )
                        }
                    }
                    Button("Start Intervalometer") {
                        model.startIntervalometer()
                        dismiss()
                    }
                    .disabled(model.isAutomationRunning)
                } header: {
                    Text("Intervalometer")
                } footer: {
                    Text("Time-lapses and timed sequences. For bulb exposures, set the camera's mode dial to B.")
                }

                if model.capabilities.contains(.properties) {
                    Section {
                        Stepper(value: $model.bracket.frames, in: 3...9, step: 2) {
                            LabeledContent("Frames", value: "\(model.bracket.frames)")
                        }
                        Stepper(value: $model.bracket.stepsBetweenFrames, in: 1...9) {
                            LabeledContent("Spacing", value: Self.ev(model.bracket.stepsBetweenFrames))
                        }
                        Button("Shoot Bracket") {
                            model.startBracketing()
                            dismiss()
                        }
                        .disabled(model.isAutomationRunning)
                    } header: {
                        Text("Exposure bracketing")
                    } footer: {
                        Text(
                            "Shoots darker and brighter frames around the current exposure for HDR, " +
                            "using exposure compensation (P, Tv or Av mode)."
                        )
                    }
                }

                if model.capabilities.contains(.bulb) {
                    Section {
                        Stepper(value: $bulbSeconds, in: 1...3600, step: bulbSeconds < 60 ? 1 : 15) {
                            LabeledContent("Exposure", value: Self.duration(bulbSeconds))
                        }
                        Button("Start Bulb Exposure") {
                            model.startBulb(seconds: bulbSeconds)
                            dismiss()
                        }
                        .disabled(model.isAutomationRunning)
                    } header: {
                        Text("Bulb timer")
                    } footer: {
                        Text("Holds the shutter open for exactly this long. Set the camera's mode dial to B first.")
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Automation")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 560)
        #endif
    }

    static func duration(_ seconds: Double) -> String {
        let total = Int(seconds)
        if total < 60 { return "\(total) s" }
        let minutes = total / 60
        let rest = total % 60
        return rest == 0 ? "\(minutes) min" : "\(minutes) min \(rest) s"
    }

    static func ev(_ steps: Int) -> String {
        let whole = steps / 3
        let fraction = ["", "1/3", "2/3"][steps % 3]
        if whole == 0 { return "\(fraction) EV" }
        return fraction.isEmpty ? "\(whole) EV" : "\(whole) \(fraction) EV"
    }
}
