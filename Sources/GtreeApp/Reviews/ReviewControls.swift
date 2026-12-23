import SwiftUI

/// Compact, emerald-accented choices that share the workspace's hover treatment.
struct ReviewTabs<Option: Hashable>: View {
    let options: [Option]
    @Binding var selection: Option
    let title: (Option) -> String

    var body: some View {
        HStack(spacing: 3) {
            ForEach(options, id: \.self) { option in
                Button { selection = option } label: {
                    Text(title(option))
                        .font(.system(size: 11, weight: selection == option ? .semibold : .medium))
                        .foregroundStyle(selection == option ? Theme.accent : Theme.secondary)
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 7)
                        .frame(maxWidth: .infinity)
                        .background(selection == option ? Theme.accent.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 7))
                        .contentShape(Rectangle())
                }
                .buttonStyle(InteractiveStyle(radius: 7))
                .accessibilityAddTraits(selection == option ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Theme.canvas.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.border.opacity(0.75), lineWidth: 1))
    }
}

struct ReviewChooser<Option: Hashable, Row: View>: View {
    let label: String
    var symbol = ""
    let options: [Option]
    let selection: Option?
    let action: (Option) -> Void
    var searchText: ((Option) -> String)? = nil
    var searchPlaceholder = "Search branches"
    var expanded = false
    var compact: Bool? = nil
    @ViewBuilder let row: (Option) -> Row
    @State private var presented = false
    @State private var query = ""

    var body: some View {
        Button { query = ""; presented.toggle() } label: {
            HStack(spacing: 6) {
                if !symbol.isEmpty { Image(systemName: symbol) }
                Text(label).lineLimit(1).truncationMode(.middle)
                if expanded { Spacer(minLength: 6) }
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
        }
        .buttonStyle(SoftButton(active: presented, compact: compact ?? !expanded))
        .popover(isPresented: $presented, arrowEdge: .bottom) {
            VStack(spacing: 3) {
                if searchText != nil {
                    HStack(spacing: 7) {
                        Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted)
                        TextField(searchPlaceholder, text: $query).textFieldStyle(.plain)
                    }.padding(9).background(Theme.canvas, in: RoundedRectangle(cornerRadius: 8)).padding(7)
                }
                ViewThatFits(in: .vertical) {
                    choices.fixedSize(horizontal: false, vertical: true)
                    ScrollView { choices }.compactScrollbars()
                }
            }
            .frame(width: expanded ? 300 : 248)
            .frame(maxHeight: 320)
            .background(Theme.panel)
        }
        .tint(Theme.accent)
    }

    private var filteredOptions: [Option] {
        guard let searchText, !query.isEmpty else { return options }
        return options.filter { searchText($0).localizedCaseInsensitiveContains(query) }
    }

    private var choices: some View {
        VStack(spacing: 3) {
            ForEach(filteredOptions, id: \.self) { option in
                Button { presented = false; action(option) } label: {
                    HStack(spacing: 8) {
                        row(option).frame(maxWidth: .infinity, alignment: .leading)
                        if selection != nil {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Theme.accent)
                                .opacity(selection == option ? 1 : 0)
                                .frame(width: 13)
                        }
                    }.padding(8).contentShape(Rectangle())
                }.buttonStyle(InteractiveStyle(radius: 7))
            }
            if filteredOptions.isEmpty { Text(query.isEmpty ? "No available choices" : "No matching choices").font(.system(size: 12)).foregroundStyle(Theme.muted).padding(10) }
        }.padding(7)
    }
}
