import SwiftUI

// MARK: - Panel picker

/// The quiet last row of the panel's preset picker. ↵ on it, or a click, opens Settings › Presets, where + adds them.
struct BrowsePresetsRow: View {
    @ObservedObject var model: PanelModel

    var body: some View {
        let isHighlighted = model.browseRowHighlighted
        Button(action: model.onOpenGallery) {
            HStack(spacing: Spacing.inner) {
                Image(systemName: "plus").font(.system(size: 10, weight: .semibold)).frame(width: 8)
                Text("Browse more presets").font(.system(size: 14, weight: isHighlighted ? .semibold : .regular))
                Spacer()
            }
            .foregroundStyle(isHighlighted ? Theme.text : Theme.secondaryText)
            .padding(.horizontal, Spacing.gutter / 2)
            .frame(height: 40)
            .background(RoundedRectangle(cornerRadius: 8).fill(isHighlighted ? Theme.accentSoft : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.top, 4)
        .onHover { if $0 { model.highlighted = model.filteredPresets.count } }
        .accessibilityLabel("Browse more presets")
        .accessibilityHint("Opens the preset gallery in Settings")
    }
}

/// The picker's preview while "Browse more presets" is highlighted: what's in the gallery that isn't added yet.
struct BrowsePresetsPreview: View {
    @ObservedObject var model: PanelModel

    var body: some View {
        let missing = PresetGallery.all.filter { !PresetGallery.isAdded($0, in: model.store.presets) }
        VStack(alignment: .leading, spacing: Spacing.section) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Preset gallery").font(.system(size: 17, weight: .bold))
                Text("Opens in Settings").font(.system(size: 13)).foregroundStyle(Theme.secondaryText)
            }
            Text(missing.isEmpty ? "You have every ready-made preset. You can still edit them or write your own."
                                 : "Ready-made presets you can add and then change.")
                .font(.system(size: 14)).foregroundStyle(Theme.controlText).lineSpacing(3)
            if !missing.isEmpty {
                VStack(alignment: .leading, spacing: Spacing.item) {
                    ForEach(missing.prefix(6)) { template in
                        HStack(spacing: Spacing.item) {
                            PresetDot(hex: template.colorHex)
                            Text(template.name).font(.system(size: 13, weight: .semibold))
                            Text(PresetGallery.blurb(for: template)).font(.system(size: 13)).foregroundStyle(Theme.secondaryText)
                                .lineLimit(1)
                        }
                    }
                    if missing.count > 6 {
                        Text("and \(missing.count - 6) more").font(.system(size: 13)).foregroundStyle(Theme.secondaryText)
                    }
                }
            }
            Spacer()
        }
        .padding(.horizontal, Spacing.gutter)
        .padding(.vertical, Spacing.section)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.strip)
    }
}
