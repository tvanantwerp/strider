import KeyboardShortcuts

/// The owner's global keyboard shortcuts. They work whichever app is in front.
///
/// The owner can change or clear each one in Settings; the library saves the choice.
extension KeyboardShortcuts.Name {
    /// Raises the speed one step. ⌃⌥↑ unless changed.
    static let speedUp = Self("speedUp", initial: .init(.upArrow, modifiers: [.control, .option]))
    /// Lowers the speed one step. ⌃⌥↓ unless changed.
    static let speedDown = Self("speedDown", initial: .init(.downArrow, modifiers: [.control, .option]))
    /// Pauses a moving belt or resumes a paused one. ⌃⌥. unless changed.
    static let pauseResume = Self("pauseResume", initial: .init(.period, modifiers: [.control, .option]))
    /// Starts the belt. No shortcut until the owner sets one.
    static let startWalk = Self("startWalk")
}
