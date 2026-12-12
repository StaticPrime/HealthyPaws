import HealthyPawsKit
import PuggleLink
import SwiftUI

/// Settings ▸ Integrations: how GuardDog, PMail and TidyPaws stand with HealthyPaws.
struct IntegrationsView: View {
    let model: AppModel

    var body: some View {
        Form {
            if let status = model.integrations {
                Section("GuardDog") {
                    if !status.guardDogInstalled {
                        row("Not installed", "circle.dashed",
                            "With GuardDog, HealthyPaws can see what a program has been doing on the network, and have it cut off.")
                    } else if status.guardDogLinked || model.worksWith(.guardDog) {
                        toggle(.guardDog, "GuardDog sends HealthyPaws programs to scan. HealthyPaws can ask GuardDog what "
                            + "a program has been doing, and have it cut off if you say so.")
                    } else {
                        row("Installed", "circle", "This version of GuardDog can’t work with HealthyPaws yet.")
                    }
                    if let asked = status.guardDogAsked { last(asked) }
                }
                Section("PMail") {
                    if !status.pMailInstalled {
                        row("Not installed", "circle.dashed",
                            "PMail can have HealthyPaws scan attachments and check mail for phishing.")
                    } else if status.pMailLinked == true || model.worksWith(.pMail) {
                        toggle(.pMail, "PMail has HealthyPaws scan attachments before you open them, and check mail for "
                            + "phishing.")
                    } else {
                        row("Installed", "circle", "This version of PMail can’t work with HealthyPaws yet.")
                    }
                    if let asked = status.pMailAsked { last(asked) }
                }
                // A Helper from before TidyPaws doesn't say, and can't work with it.
                if let installed = status.tidyPawsInstalled {
                    Section("TidyPaws") {
                        if !installed {
                            row("Not installed", "circle.dashed",
                                "TidyPaws can show how HealthyPaws is protecting your Mac on its Tidy Up page, and start "
                                    + "a Quick Scan.")
                        } else {
                            toggle(.tidyPaws, "TidyPaws shows how HealthyPaws is protecting your Mac on its Tidy Up page, "
                                + "and can start a Quick Scan.")
                        }
                        if let asked = status.tidyPawsAsked { last(asked) }
                    }
                }
                Section {
                    Text("Turning one off here turns it off in that app too. What GuardDog and PMail send is checked "
                        + "with the types ticked for them on the Definitions page, and a Quick Scan TidyPaws starts looks "
                        + "for Mac threats, as one started here does. None of it leaves your Mac.")
                        .font(.caption).foregroundStyle(Theme.textSecondary)
                }
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .task { await model.loadIntegrations() }
    }

    /// One answer for the two apps: giving it here gives it there.
    private func toggle(_ partner: LinkCaller, _ detail: String) -> some View {
        Toggle(isOn: Binding(get: { model.worksWith(partner) }, set: { model.setIntegration(partner, $0) })) {
            Text("Work with \(partner.name)")
            Text(detail)
        }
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
