import BlurtDesign
import BlurtiOSCore
import SwiftUI

/// A local set of common characters. No recents are recorded.
struct EmojiPalette: View {
  private struct Group {
    let name: String
    let symbol: String
    let emojis: [String]
  }

  private static let groups: [Group] = [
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
  ].map { Group(name: $0.0, symbol: $0.1, emojis: $0.2.map(String.init)) }

  let engine: BlurtKeyboardEngine
  let scheme: ColorScheme
  let category: Int
  let select: (Int?) -> Void
  @State private var deletePress: KeyPressOrder.Press?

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
          Image(systemName: group.symbol)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(index == category ? BlurtTint.field(scheme) : Color.clear, in: Circle())
            .keyboardHitArea()
        }
        .accessibilityLabel(group.name)
        .accessibilityAddTraits(index == category ? .isSelected : [])
      }
      deleteKey
    }
    .frame(height: DesignTokens.Metrics.glyphHit)
    .foregroundStyle(BlurtTint.legend(scheme))
  }

  private var deleteKey: some View {
    Image(systemName: deletePress != nil ? "delete.left.fill" : "delete.left")
      .font(.system(size: DesignTokens.Typography.sizeGlyph, weight: DesignTokens.Typography.weightGlyph))
      .frame(width: DesignTokens.Metrics.glyphHit, height: DesignTokens.Metrics.glyphHit)
      .keyboardHitArea()
      .brightness(deletePress != nil ? DesignTokens.Metrics.opacityPressBrighten : 0)
      .gesture(
        KeyTouchGesture(
          onChanged: { sample in
            if deletePress == nil {
              deletePress = engine.press(.backspace)
            } else if abs(sample.translation.width) > 60 || abs(sample.translation.height) > 60 {
              clearDeletePress()
            }
          },
          onEnded: { _ in
            if let deletePress { engine.release(deletePress) }
            deletePress = nil
          },
          onCancelled: clearDeletePress
        )
      )
      .onDisappear { clearDeletePress() }
      .onChange(of: engine.state.gestureResetID) { clearDeletePress() }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("Delete")
      .accessibilityAddTraits(.isButton)
      .accessibilityAction {
        engine.tap(.backspace)
      }
  }

  private func clearDeletePress() {
    if let deletePress { engine.cancel(deletePress) }
    deletePress = nil
  }

  private func grid(rowHeight: CGFloat) -> some View {
    ScrollView(.horizontal) {
      LazyHGrid(
        rows: Array(repeating: GridItem(.fixed(rowHeight), spacing: 0), count: Int(DesignTokens.Metrics.emojiRows)),
        spacing: 0
      ) {
        ForEach(Self.groups[category].emojis, id: \.self) { symbol in
          Button {
            engine.insertEmoji(symbol)
          } label: {
            Text(verbatim: symbol).font(.largeTitle)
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
}
