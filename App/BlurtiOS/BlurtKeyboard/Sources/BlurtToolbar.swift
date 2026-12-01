import BlurtDesign
import BlurtiOSCore
import KeyboardKit
import SwiftUI

/// The bar above the keys — where Apple's keyboard shows its predictions,
/// empty on KeyboardKit's free core — with Blurt's own in it: the key-term
/// field while a term is being typed; the Full Access note as the whole bar
/// when the App Group is out of reach (without it nothing else here can
/// work, and the user has to be told where to go); else the status line
/// (`VoiceNotice`, through `KeyboardModel.statusLine`: why a tap opens
/// Blurt, the words still being made, the countdown, where the words went)
/// and the + at the trailing end. The line is a key too — a tap on it does
/// what it says — through the same path as a tap on the mic
/// (`KeyboardModel.tapMic`), so the words and the tap can never disagree.
/// Ready and idle, the line's place holds the active style's chip when there
/// is a style to pick (`StyleKey`), and the bar is the row of styles once it
/// is tapped (`StylePicker`); with only Default, ready and idle is wordless,
/// as Apple's bar is before the first word.
///
/// With the mic in the bar (`MicPlacement.bar`) the bar has three columns:
/// the line or the chip, the mic at the centre (`BarMicKey`), and the +.
struct BlurtToolbar: View {
  var model: BlurtiOSCore.KeyboardModel
  /// What the bar's mic presses through, as the row's key does.
  var actionHandler: any KeyboardActionHandler
  @EnvironmentObject private var keyboardContext: KeyboardContext

  var body: some View {
    let scheme = keyboardContext.colorScheme
    ZStack {
      if model.termDraft != nil {
        TermField(model: model)
      } else if !model.hasFullAccess {
        note(scheme)
      } else if model.showsStylePicker {
        StylePicker(model: model)
      } else if model.micPlacement == .bar {
        micCentred(scheme)
      } else {
        HStack(spacing: 0) {
          line(scheme, lines: 1)
          if model.showsStyleChip { StyleKey(model: model) }
          Spacer(minLength: 0)
          AddTermKey(model: model)
        }
        .padding(.horizontal, DesignTokens.Metrics.addtermInset)
      }
    }
    .frame(maxWidth: .infinity)
    .frame(height: DesignTokens.Metrics.voicebarHeight)
  }

  /// The bar with the mic in it: three columns, the outer two of equal width,
  /// so the mic sits at the bar's centre whatever the line or the chip
  /// beside it holds.
  private func micCentred(_ scheme: ColorScheme) -> some View {
    HStack(spacing: 0) {
      HStack(spacing: 0) {
        line(scheme, lines: 2)
        if model.showsStyleChip { StyleKey(model: model) }
        Spacer(minLength: 0)
      }
      .frame(maxWidth: .infinity)
      BarMicKey(model: model, actionHandler: actionHandler)
      HStack(spacing: 0) {
        Spacer(minLength: 0)
        AddTermKey(model: model)
      }
      .frame(maxWidth: .infinity)
    }
    .padding(.horizontal, DesignTokens.Metrics.addtermInset)
  }

  /// The note is the key: it fills the bar, and a tap opens the app's setup.
  private func note(_ scheme: ColorScheme) -> some View {
    Button {
      model.tapMic()
    } label: {
      Text(model.statusLine?.text ?? VoiceNotice.Copy.fullAccess)
        .font(.system(size: DesignTokens.Typography.sizeLine))
        .foregroundStyle(BlurtTint.notice(scheme))
        .lineLimit(1)
        .minimumScaleFactor(0.8)  // literal-ok: the note may shrink a little on a narrow phone
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .buttonStyle(KeyPressStyle())
    .accessibilityLabel("Start Blurt")
  }

  /// One line in the notice colour, or nothing. Up to `lines` lines: two
  /// beside the bar's mic, where the line has a third of the bar's width.
  @ViewBuilder
  private func line(_ scheme: ColorScheme, lines: Int) -> some View {
    if let line = model.statusLine {
      Button {
        model.tapMic()
      } label: {
        Text(line.text)
          .font(.system(size: DesignTokens.Typography.sizeLine))
          .foregroundStyle(BlurtTint.notice(scheme))
          .lineLimit(lines)
          .multilineTextAlignment(.leading)
          .minimumScaleFactor(0.8)  // literal-ok: a long line may shrink a little on a narrow phone
          .padding(.horizontal, DesignTokens.Metrics.termPad)
          .frame(maxHeight: .infinity)
      }
      .buttonStyle(KeyPressStyle())
      .accessibilityIdentifier("blurt-line")
    }
  }
}
