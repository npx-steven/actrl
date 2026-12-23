import SwiftUI

/// A heading over a card of rows.
struct SettingsSection<Rows: View>: View {
    let title: String
    @ViewBuilder let rows: Rows

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.label) {
            Text(title)
                .font(Theme.Fonts.section)
                .foregroundStyle(Theme.Colors.textTertiary)
                .frame(height: Theme.Size.sectionLabel)
                .padding(.leading, 2)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) { rows }
                .padding(1)
                .surface(Theme.Colors.raised, border: Theme.Colors.borderSubtle, radius: Theme.Radius.settingsCard)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

/// Text on the left, one control on the right.
struct SettingsRow<Leading: View, Control: View>: View {
    let label: String
    let detail: String
    @ViewBuilder var leading: Leading
    @ViewBuilder let control: Control

    var body: some View {
        HStack(spacing: 16) {
            HStack(spacing: 10) {
                leading
                VStack(alignment: .leading, spacing: 2) {
                    Text(label).font(Theme.Fonts.rowLabel).foregroundStyle(Theme.Colors.textPrimary)
                    Text(detail)
                        .font(Theme.Fonts.rowDetail)
                        .lineSpacing(1.5)
                        .foregroundStyle(Theme.Colors.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            control.fixedSize()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(minHeight: 55)
    }
}

extension SettingsRow where Leading == EmptyView {
    init(label: String, detail: String, @ViewBuilder control: () -> Control) {
        self.init(label: label, detail: detail, leading: { EmptyView() }, control: control)
    }
}

struct RowDivider: View {
    var body: some View { Theme.Colors.divider.frame(height: 1) }
}
