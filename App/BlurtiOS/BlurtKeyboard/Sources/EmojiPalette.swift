import BlurtDesign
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

  let handler: any KeyboardActionHandler
  let scheme: ColorScheme
  let close: () -> Void
  @State private var category = 0

  var body: some View {
    VStack(spacing: 0) {
      ScrollView(.horizontal) {
        LazyHGrid(
          rows: Array(repeating: GridItem(.flexible(), spacing: 0), count: Int(DesignTokens.Metrics.emojiRows)),
          spacing: 0
        ) {
          ForEach(Array(Self.groups[category].2), id: \.self) { symbol in
            Button {
              press(.emoji(Emoji(symbol)))
            } label: {
              Text(verbatim: String(symbol)).font(.largeTitle)
                .frame(width: DesignTokens.Metrics.glyphHit)
                .frame(maxHeight: .infinity)
                .keyboardHitArea()
            }
            .accessibilityIdentifier("emoji-\(symbol)")
          }
        }
      }
      .scrollIndicators(.hidden)
      .id(category)
      controls
    }
    .buttonStyle(KeyPressStyle())
    .padding(.horizontal, DesignTokens.Metrics.marginSide)
    .dynamicTypeSize(...DynamicTypeSize.large)
    .accessibilityAction(.escape, close)
  }

  private var controls: some View {
    HStack(spacing: 0) {
      Button("ABC", action: close).frame(minWidth: DesignTokens.Metrics.glyphHit)
      ForEach(Self.groups.indices, id: \.self) { index in
        let group = Self.groups[index]
        Button {
          category = index
        } label: {
          Image(systemName: group.1)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(index == category ? BlurtTint.field(scheme) : Color.clear, in: Circle())
            .keyboardHitArea()
        }
        .accessibilityLabel(group.0)
        .accessibilityAddTraits(index == category ? .isSelected : [])
      }
      GlyphKey(symbol: "delete.left", tint: BlurtTint.legend(scheme), label: "Delete") { press(.backspace) }
    }
    .frame(height: DesignTokens.Metrics.glyphHit)
    .foregroundStyle(BlurtTint.legend(scheme))
  }

  private func press(_ action: KeyboardAction) {
    handler.handle(.press, on: action)
    handler.handle(.release, on: action)
  }
}
