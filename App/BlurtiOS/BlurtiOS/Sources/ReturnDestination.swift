import Foundation

/// Fixed launch URLs only. Never forward a caller's URL, selected text or
/// a conversation ID. In particular, sms: opens a new draft in Messages.
struct ReturnDestination {
  let title: String
  let url: URL?

  init(host: String) {
    let target: (String, String?) =
      switch host.lowercased() {
      case "com.apple.mobilesms":
        ("Return to Messages", nil)

      case "com.apple.mobilenotes":
        ("Return to Notes", "mobilenotes://")

      case "com.apple.reminders":
        ("Return to Reminders", "x-apple-reminderkit://")

      case "com.tinyspeck.chatlyio":
        ("Return to Slack", "slack://open")

      case "net.whatsapp.whatsapp":
        ("Return to WhatsApp", "whatsapp://")

      case "ph.telegra.telegraph":
        ("Return to Telegram", "tg://")

      case "com.google.gmail":
        ("Return to Gmail", "googlegmail://")

      case "com.microsoft.office.outlook":
        ("Return to Outlook", "ms-outlook://")

      default:
        ("Return to Previous App", nil)
      }
    title = target.0
    url = target.1.flatMap { URL(string: $0) }
  }
}
