import SwiftUI
import UIKit

/// The app icons Cue offers: the same quotation mark, its two marks lying over each other as glass. The first twelve are
/// white on muted grounds; the last eight put their colours elsewhere (user, 2026-12-30: "有没有其他的这种搭配方式啊"): one
/// colour and its paler glass on white, and a white mark under deep glass on a pale ground.
/// Sage is the primary icon (`AppIcon`); the others are alternate icons named `AppIcon-<Name>`
/// (`ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES`), each an Icon Composer document in `AppIcons/`, so the system draws
/// their dark, clear and tinted looks. `AppIconPreview-<Name>` is a rendered picture of each, light and dark, for the
/// picker: an app icon can't be loaded as an image. `tools/app_icons.py` draws them all.
enum AppIconChoice: String, CaseIterable, Identifiable {
    case sage, ink, mist, indigo, heather, rose, clay, olive, teal, navy, graphite, moss
    case coral, fern, plum, newsprint
    case honey, petal, lavender, mint

    var id: Self { self }

    var title: String { rawValue.capitalized }

    /// `nil` for the primary icon.
    var alternateName: String? { self == .sage ? nil : "AppIcon-\(title)" }

    var previewName: String { "AppIconPreview-\(title)" }

    var preview: Image { Image(previewName) }

    static var current: AppIconChoice {
        allCases.first { $0.alternateName == UIApplication.shared.alternateIconName } ?? .sage
    }
}

/// Settings' row: the icon in use beside its name, opening the picker.
struct AppIconRow: View {
    @State private var choice = AppIconChoice.current

    var body: some View {
        Section {
            NavigationLink {
                AppIconPicker(choice: $choice)
            } label: {
                LabeledContent("App Icon") {
                    HStack(spacing: 10) {
                        Text(choice.title)
                        choice.preview
                            .resizable()
                            .frame(width: 29, height: 29)
                            .clipShape(.rect(cornerRadius: 29 * AppIconPicker.cornerRatio, style: .continuous))
                    }
                }
            }
        }
    }
}

/// Every icon in a grid; the one in use is ringed. A tap switches at once (iOS then says so in an alert of its own).
struct AppIconPicker: View {
    @Binding var choice: AppIconChoice

    /// The Home Screen's corner radius for an icon of a given side.
    static let cornerRatio: CGFloat = 0.2237
    private let side: CGFloat = 72

    var body: some View {
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 22) {
                ForEach(AppIconChoice.allCases) { icon in
                    Button {
                        pick(icon)
                    } label: {
                        VStack(spacing: 8) {
                            icon.preview
                                .resizable()
                                .frame(width: side, height: side)
                                .clipShape(.rect(cornerRadius: side * Self.cornerRatio, style: .continuous))
                                .padding(5)
                                .overlay {
                                    if icon == choice {
                                        RoundedRectangle(cornerRadius: (side + 10) * Self.cornerRatio, style: .continuous)
                                            .strokeBorder(Color.primary, lineWidth: 2.5)
                                    }
                                }
                            Text(icon.title)
                                .font(.footnote)
                                .foregroundStyle(icon == choice ? .primary : .secondary)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(icon == choice ? .isSelected : [])
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 24)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("App Icon")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func pick(_ icon: AppIconChoice) {
        guard icon != choice else { return }
        Task {
            do {
                try await UIApplication.shared.setAlternateIconName(icon.alternateName)
                choice = icon
            } catch {
                print("App icon: \(error.localizedDescription)")
            }
        }
    }
}
