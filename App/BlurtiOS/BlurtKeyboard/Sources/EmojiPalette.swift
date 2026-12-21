import BlurtDesign
import BlurtiOSCore
import KeyboardKit
import SwiftUI

/// A local set of common characters. No recents are recorded.
struct EmojiPalette: View {
  private static let groups = [
    (
      "Smileys", "face.smiling",
      "😀😃😄😁😆😅😂🤣🥲🥹☺️😊😇🙂🙃😉😌😍🥰😘😗😙😚😋😛😝😜🤪🤨🧐🤓😎🥸🤩🥳🙂‍↕️😏😒🙂‍↔️😞😔😟😕🙁☹️😣😖😫😩🥺😢😭😮‍💨😤😠😡🤬🤯😳🥵🥶😱😨😰😥😓🤗🤔🫣🤭🫢🫡🤫🫠🤥😶😐😑😬🙄😯😦😧😮😲🥱😴🤤😪😵😵‍💫🤐🥴🤢🤮🤧😷🤒🤕🤑🤠😈👿👻💀👽💩🤡🤖🎃😺😹😻🙈🙉🙊"
    ),
    ("People", "hand.wave", "👋🤚🖐️✋🖖🫶👌🤌🤏✌️🤞🫰🤟🤘🤙👈👉👆👇☝️🫵👍👎✊👊🤛🤜👏🙌👐🤲🤝🙏✍️💅🤳💪🦾🦵🦶👀👁️👅👄👶🧒👧🧑👨👩👴👵👮👷🧑‍⚕️👩‍💻👨‍💻🧑‍🚀🥷🦸🧙🧚🧜🧛🧝🧞🧟🙍🙅🙆💁🙋🤦🤷💃🕺👯🧘🏃🚶"),
    ("Nature", "pawprint", "🐶🐱🐭🐹🐰🦊🐻🐼🐨🐯🦁🐮🐷🐸🐵🐔🐧🐦🐤🦆🦅🦉🦇🐺🐴🦄🐝🦋🐛🐌🐞🐜🐢🐍🦖🐙🦀🐠🐬🐳🦈🐊🐘🦒🐒🐕🐈🐾🌵🎄🌲🌳🌴🌱🌿☘️🍀🍁🍂🍃🌷🌹🌸🌻🌼🌍🌎🌏🌕🌙⭐️🌟✨⚡️🔥🌈☀️🌤️☁️🌧️❄️☃️💨💧🌊"),
    ("Food", "fork.knife", "🍏🍎🍐🍊🍋🍌🍉🍇🍓🫐🍈🍒🍑🥭🍍🥥🥝🍅🍆🥑🥦🥒🌶️🌽🥕🥔🥐🍞🥯🥨🧀🥚🍳🥞🥓🍗🍔🍟🍕🌭🥪🌮🌯🥗🍝🍜🍣🍱🍚🍿🍦🍩🍪🎂🍰🍫🍬🥛☕️🍵🧋🍺🍻🥂🍷🥃🍸🍹🍾"),
    ("Activities", "soccerball", "⚽️🏀🏈⚾️🎾🏐🏉🥏🎱🏓🏸🏒⛳️🏹🎣🥊🛹⛸️🎿🏂🏋️🤸🏄🏊🚴🏆🥇🏅🎪🎭🎨🎬🎤🎧🎼🎹🥁🎷🎸🎻🎲🎯🎳🎮🧩🚗🚕🚌🚓🚑🚒🚚🚲🚂🚆✈️🚀🚁⛵️🏠🏢🏥🏖️🌋🏔️⛺️🌅🌃"),
    ("Objects", "lightbulb", "⌚️📱💻⌨️🖥️📷📸🎥📺📞⏰⏳🔋💡💸💰💎🛠️⚙️🔑🎁🎈🎉🎊🎀🛍️✉️📦📫📅📚📌📎📝✏️🔍🔒🔔📣💬💭🎵🎶"),
    ("Symbols", "heart", "❤️🩷🧡💛💚💙💜🖤🩶🤍🤎💔❤️‍🔥❤️‍🩹💕💞💖💘💝💗💓💟❣️💋💯💢💥💫💦💤✨✅❌⭕️⚠️🚫❗️❓‼️⁉️♻️🔴🟠🟡🟢🔵🟣⚫️⚪️🟤⬆️⬇️⬅️➡️🔄▶️⏸️🏁🚩🏳️‍🌈"),
  ]

  let services: KeyboardServices
  let scheme: ColorScheme
  let category: Int
  let select: (Int?) -> Void
  @State private var deleting = false

  var body: some View {
    VStack(spacing: 0) {
      // A horizontal scroll view can size flexible rows to their content,
      // clipping the emoji while leaving space above and below the grid.
      GeometryReader { area in
        grid(rowHeight: area.size.height / DesignTokens.Metrics.emojiRows)
      }
      controls
    }
    .buttonStyle(KeyPressStyle())
    .padding(.horizontal, DesignTokens.Metrics.marginSide)
    .dynamicTypeSize(...DynamicTypeSize.large)
    .accessibilityAction(.escape) { select(nil) }
  }

  private var controls: some View {
    HStack(spacing: 0) {
      Button {
        select(nil)
      } label: {
        Text("ABC")
          .frame(width: DesignTokens.Metrics.glyphHit, height: DesignTokens.Metrics.glyphHit)
          .keyboardHitArea()
      }
      ForEach(Self.groups.indices, id: \.self) { index in
        let group = Self.groups[index]
        Button {
          select(index)
        } label: {
          Image(systemName: group.1)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(index == category ? BlurtTint.field(scheme) : Color.clear, in: Circle())
            .keyboardHitArea()
        }
        .accessibilityLabel(group.0)
        .accessibilityAddTraits(index == category ? .isSelected : [])
      }
      deleteKey
    }
    .frame(height: DesignTokens.Metrics.glyphHit)
    .foregroundStyle(BlurtTint.legend(scheme))
  }

  private var deleteKey: some View {
    Image(systemName: "delete.left")
      .font(.system(size: DesignTokens.Typography.sizeGlyph, weight: DesignTokens.Typography.weightGlyph))
      .frame(width: DesignTokens.Metrics.glyphHit, height: DesignTokens.Metrics.glyphHit)
      .keyboardHitArea()
      .brightness(deleting ? DesignTokens.Metrics.opacityPressBrighten : 0)
      .keyboardButtonGestures(
        for: .backspace,
        actionHandler: services.actionHandler,
        repeatTimer: services.repeatGestureTimer,
        calloutContext: nil,
        isPressed: $deleting
      )
      .keyboardGestureConfiguration(GestureButtonConfiguration(repeatDelay: BackspaceRepeat.delay))
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("Delete")
      .accessibilityAddTraits(.isButton)
      .accessibilityAction { press(.backspace) }
  }

  private func grid(rowHeight: CGFloat) -> some View {
    ScrollView(.horizontal) {
      LazyHGrid(
        rows: Array(repeating: GridItem(.fixed(rowHeight), spacing: 0), count: Int(DesignTokens.Metrics.emojiRows)),
        spacing: 0
      ) {
        ForEach(Array(Self.groups[category].2), id: \.self) { symbol in
          Button {
            press(.emoji(Emoji(symbol)))
          } label: {
            Text(verbatim: String(symbol)).font(.largeTitle)
              .lineLimit(1)
              .minimumScaleFactor(0.7)
              .frame(width: DesignTokens.Metrics.glyphHit, height: rowHeight)
              .keyboardHitArea()
          }
          .accessibilityIdentifier("emoji-\(symbol)")
        }
      }
    }
    .scrollIndicators(.hidden)
    .id(category)
  }

  private func press(_ action: KeyboardAction) {
    services.actionHandler.handle(.press, on: action)
    services.actionHandler.handle(.release, on: action)
  }
}
