import HealthyPawsKit
import SwiftUI

/// Settings ▸ Integrations: how GuardDog and PMail stand with HealthyPaws.
struct IntegrationsView: View {
    let model: AppModel

    var body: some View {
        Form {
            if let status = model.integrations {
                Section("GuardDog") {
                    if !status.guardDogInstalled {
                        row("Not installed", "circle.dashed",
                            "With GuardDog, HealthyPaws can see what a program has been doing on the network, and have it cut off.")
                    } else if status.guardDogLinked {
                        row("Connected", "checkmark.circle.fill",
                            "HealthyPaws can ask GuardDog what a program has been doing, and have it cut off if you say so.")
                    } else {
                        row("Installed", "circle", "HealthyPaws can’t ask this version of GuardDog anything yet.")
                    }
                    if let asked = status.guardDogAsked { last(asked) }
                }
                Section("PMail") {
                    if !status.pMailInstalled {
                        row("Not installed", "circle.dashed", "PMail can have HealthyPaws check attachments.")
                    } else {
                        row("Installed", status.pMailAsked == nil ? "circle" : "checkmark.circle.fill",
                            status.pMailAsked == nil ? "It hasn’t asked HealthyPaws to check anything yet."
                                : "It has HealthyPaws check attachments.")
                    }
                    if let asked = status.pMailAsked { last(asked) }
                }
                Section {
                    Text("Only PuggleSoft’s own apps can ask HealthyPaws anything, and what they ask never leaves your Mac.")
                        .font(.caption).foregroundStyle(Theme.textSecondary)
                }
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity)
            }
        }
        .formStyle(.grouped)
        .task { await model.loadIntegrations() }
    }

    private func row(_ title: String, _ symbol: String, _ detail: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(Theme.textSecondary)
            }
        } icon: {
            Image(systemName: symbol)
                .foregroundStyle(symbol == "checkmark.circle.fill" ? Theme.accentText : Theme.textSecondary)
        }
    }

    private func last(_ date: Date) -> some View {
        Text("Last asked \(date.formatted(.relative(presentation: .named))).")
            .font(.caption).foregroundStyle(Theme.textSecondary)
    }
}
