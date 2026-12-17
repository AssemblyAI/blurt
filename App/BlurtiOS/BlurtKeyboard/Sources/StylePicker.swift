import BlurtDesign
import BlurtiOSCore
import SwiftUI

/// Stay inside the keyboard panel and scroll the selected style into view.
struct StylePicker: View {
  let menu: StyleMenu
  let scheme: ColorScheme
  let choose: (String) -> Void

  var body: some View {
    ScrollViewReader { scroller in
      ScrollView {
        VStack(spacing: 0) {
          ForEach(menu.items) { item in
            if item.id != menu.items.first?.id { Divider() }
            option(item)
              .id(item.id)
          }
        }
        .background(
          Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: DesignTokens.Metrics.termPad)
        )
        .padding(.vertical, DesignTokens.Metrics.styleChipPad)
      }
      .scrollBounceBehavior(.basedOnSize)
      .onAppear { scroller.scrollTo(menu.activeID, anchor: .center) }
    }
  }

  private func option(_ item: StyleMenu.Item) -> some View {
    let active = item.id == menu.activeID
    return Button {
      choose(item.id)
    } label: {
      HStack {
        Text(item.name).multilineTextAlignment(.leading)
        Spacer()
        if active {
          Image(systemName: "checkmark")
            .font(.body.bold())
            .foregroundStyle(BlurtTint.signal(scheme))
            .accessibilityHidden(true)
        }
      }
      .padding(.horizontal, DesignTokens.Metrics.termPad)
      .frame(minHeight: DesignTokens.Metrics.glyphHit)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(active ? .isSelected : [])
  }
}
