import SwiftUI
import UIKit
import EmbedLinkCore

// v0.13.4: Keyboard and mouse types with the iPhone's own keyboard. A bar of computer keys sits on top of it (Esc,
// Tab, Ctrl, Alt/⌥, Win/⌘/Super, arrows, Del, Home/End, PgUp/PgDn, F1–F12). Modifiers stick until the next key, so
// Ctrl then C sends Ctrl+C. Tapping a modifier twice presses it on its own (Start menu, Spotlight…).

/// An invisible view that takes the system keyboard. UIKeyInput only (no UITextInput), so iOS doesn't autocorrect,
/// predict or capitalize: every key goes to the computer as typed.
final class KeyCaptureView: UIView, UIKeyInput {
    var onText: (String) -> Void = { _ in }
    var onKeys: ([String]) -> Void = { _ in }
    var onHide: () -> Void = {}
    private(set) var mods: [String] = []
    private var os: KeyboardOS = .windows
    private lazy var bar = KeyBar(owner: self)

    // UITextInputTraits
    var autocorrectionType: UITextAutocorrectionType = .no
    var autocapitalizationType: UITextAutocapitalizationType = .none
    var spellCheckingType: UITextSpellCheckingType = .no
    var smartQuotesType: UITextSmartQuotesType = .no
    var smartDashesType: UITextSmartDashesType = .no
    var smartInsertDeleteType: UITextSmartInsertDeleteType = .no
    var keyboardType: UIKeyboardType = .asciiCapable
    var keyboardAppearance: UIKeyboardAppearance = .dark
    var returnKeyType: UIReturnKeyType = .default
    var inlinePredictionType: UITextInlinePredictionType = .no

    override var canBecomeFirstResponder: Bool { true }
    override var inputAccessoryView: UIView? { bar }
    var hasText: Bool { true }  // so ⌫ always fires, even with nothing typed here

    func configure(os: KeyboardOS) {
        guard os != self.os else { return }
        self.os = os
        mods.removeAll()
        bar.rebuild()
    }

    var modifierKeys: [(label: String, key: String)] {
        os == .mac ? [("⌃", "ctrl"), ("⌥", "option"), ("⌘", "cmd")]
            : [("Ctrl", "ctrl"), ("Alt", "alt"), (os == .windows ? "Win" : "Super", os.superKey)]
    }

    func insertText(_ text: String) {
        if text == "\n" { return press("enter") }
        if !mods.isEmpty, text.count == 1 { return press(text == " " ? "space" : text.lowercased()) }
        onText(text)
    }

    func deleteBackward() { press("bksp") }

    func press(_ key: String) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onKeys(mods + [key])
        if !mods.isEmpty {
            mods.removeAll()
            bar.refresh()
        }
    }

    func toggle(_ mod: String) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if mods.contains(mod) {
            if mods == [mod] { onKeys([mod]) }  // tapped twice: press it alone
            mods.removeAll { $0 == mod }
        } else {
            mods.append(mod)
        }
        bar.refresh()
    }

    func hide() {
        _ = resignFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        let r = super.resignFirstResponder()
        onHide()
        return r
    }
}

/// The key bar above the keyboard: one scrolling row, modifiers light up while held.
final class KeyBar: UIInputView {
    private weak var owner: KeyCaptureView?
    private let scroll = UIScrollView()
    private let stack = UIStackView()
    private var modButtons: [String: UIButton] = [:]

    init(owner: KeyCaptureView) {
        self.owner = owner
        super.init(frame: CGRect(x: 0, y: 0, width: 320, height: 48), inputViewStyle: .keyboard)
        autoresizingMask = .flexibleWidth
        allowsSelfSizing = true
        scroll.showsHorizontalScrollIndicator = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .horizontal
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            heightAnchor.constraint(equalToConstant: 48),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 6),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -6),
            stack.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
            stack.heightAnchor.constraint(equalToConstant: 38),
        ])
        rebuild()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func rebuild() {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        modButtons.removeAll()
        guard let owner else { return }
        add("Esc") { owner.press("esc") }
        add("Tab") { owner.press("tab") }
        for m in owner.modifierKeys {
            modButtons[m.key] = add(m.label, mod: true) { owner.toggle(m.key) }
        }
        for (l, k) in [("←", "left"), ("↑", "up"), ("↓", "down"), ("→", "right"), ("Del", "del"), ("Home", "home"),
                       ("End", "end"), ("PgUp", "pgup"), ("PgDn", "pgdn")] {
            add(l) { owner.press(k) }
        }
        for n in 1...12 { add("F\(n)") { owner.press("f\(n)") } }
        add("⌄") { owner.hide() }
        refresh()
    }

    func refresh() {
        guard let owner else { return }
        for (k, b) in modButtons {
            let on = owner.mods.contains(k)
            b.backgroundColor = on ? UIColor(red: 1, green: 0.48, blue: 0.1, alpha: 1) : UIColor(white: 0.32, alpha: 1)
            b.setTitleColor(on ? .black : .white, for: .normal)
        }
    }

    @discardableResult
    private func add(_ title: String, mod: Bool = false, _ action: @escaping () -> Void) -> UIButton {
        let b = UIButton(type: .system)
        b.setTitle(title, for: .normal)
        b.titleLabel?.font = .monospacedSystemFont(ofSize: 15, weight: .semibold)
        b.setTitleColor(.white, for: .normal)
        b.backgroundColor = UIColor(white: mod ? 0.32 : 0.24, alpha: 1)
        b.layer.cornerRadius = 6
        b.contentEdgeInsets = UIEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
        b.addAction(UIAction { _ in action() }, for: .touchUpInside)
        b.accessibilityLabel = title
        stack.addArrangedSubview(b)
        return b
    }
}

/// SwiftUI handle: `active` shows / hides the iPhone keyboard.
struct NativeKeyboard: UIViewRepresentable {
    @Binding var active: Bool
    var os: KeyboardOS
    var onText: (String) -> Void
    var onKeys: ([String]) -> Void

    func makeUIView(context: Context) -> KeyCaptureView { KeyCaptureView(frame: CGRect(x: 0, y: 0, width: 1, height: 1)) }

    func updateUIView(_ v: KeyCaptureView, context: Context) {
        v.onText = onText
        v.onKeys = onKeys
        v.onHide = { if active { DispatchQueue.main.async { active = false } } }
        v.configure(os: os)
        if active, !v.isFirstResponder { DispatchQueue.main.async { _ = v.becomeFirstResponder() } }
        if !active, v.isFirstResponder { DispatchQueue.main.async { v.hide() } }
    }
}
