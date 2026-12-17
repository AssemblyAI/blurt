import BlurtEngine
import SwiftUI

extension AppStorage where Value == Bool {
  /// Observe the same key and unset value the engine reads for this switch.
  init(setting: SettingSwitch.Kind) {
    self.init(wrappedValue: setting.defaultValue, setting.defaultsKey)
  }
}
