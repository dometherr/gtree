import SwiftUI
import AppKit
import GtreeCore

struct PromptView: View {
    let prompt: Prompt
    @Environment(\.dismiss) var dismiss
    @State private var value = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            Text(prompt.title).font(.system(size: 21, weight: .semibold)).foregroundStyle(Theme.text)
            Text(prompt.description).font(.system(size: 13)).foregroundStyle(Theme.secondary)
            if !prompt.confirms {
                if prompt.options.isEmpty {
                    TextField(prompt.placeholder, text: $value).textFieldStyle(.plain).padding(11)
                        .background(Theme.canvas, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border))
                } else {
                    Picker("Branch", selection: $value) {
                        ForEach(prompt.options, id: \.self) { item in Text(item).tag(item) }
                    }
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(SoftButton()).keyboardShortcut(.cancelAction)
                if prompt.destructive {
                    Button(prompt.button, role: .destructive) { dismiss(); prompt.execute(value) }
                        .buttonStyle(SoftButton(active: true, activeTint: Theme.red))
                } else {
                    Button(prompt.button) { dismiss(); prompt.execute(value) }.buttonStyle(AccentButton())
                        .disabled(prompt.requiredValue.map { value != $0 } ?? (!prompt.confirms && value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
                        .keyboardShortcut(.defaultAction)
                }
            }
        }.padding(24).frame(width: 430)
            .background(Theme.panel).preferredColorScheme(.dark)
            .onAppear { value = prompt.options.first ?? "" }
    }
}

struct BranchPromptView: View {
    let prompt: BranchPrompt
    @Environment(\.dismiss) var dismiss
    @State private var name = ""
    @State private var useSelected = false
    private var baseID: String? { useSelected ? (prompt.selected?.id ?? prompt.headID) : prompt.headID }
    private var baseSubject: String { useSelected ? (prompt.selected?.subject ?? prompt.headSubject) : prompt.headSubject }
    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            Text("Create branch").font(.system(size: 21, weight: .semibold)).foregroundStyle(Theme.text)
            Text("Create and switch to a branch from:").font(.system(size: 13)).foregroundStyle(Theme.secondary)
            TextField("feature/my-change", text: $name).textFieldStyle(.plain).padding(11)
            .background(Theme.canvas, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border))
            Picker("Start from", selection: $useSelected) { if prompt.selected != nil { Text("Selected commit").tag(true) }; Text("HEAD").tag(false) }
            .pickerStyle(.segmented)
            Text(baseID.map { "\(String($0.prefix(7))) · \(baseSubject)" } ?? baseSubject)
                .font(.system(size: 13)).foregroundStyle(Theme.text).textSelection(.enabled)
            HStack { Spacer(); Button("Cancel") { dismiss() }.buttonStyle(SoftButton()).keyboardShortcut(.cancelAction); Button("Create branch") { dismiss(); prompt.execute(name, baseID) }.buttonStyle(AccentButton()).disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).keyboardShortcut(.defaultAction) }
        }.padding(24).frame(width: 430)
        .background(Theme.panel).preferredColorScheme(.dark)
        .onAppear { useSelected = prompt.selected != nil }
    }
}
