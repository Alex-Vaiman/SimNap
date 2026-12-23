import AppKit

/// A menu divider with a short label at its right end, for the lines below it.
final class LabeledDivider: NSView {
    init(_ text: String) {
        super.init(frame: NSRect(x: 0, y: 0, width: 160, height: 20))
        autoresizingMask = .width

        let line = NSBox()
        line.boxType = .separator
        let label = NSTextField(labelWithString: text)
        label.font = .menuFont(ofSize: NSFont.smallSystemFontSize)
        label.textColor = .tertiaryLabelColor
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        for view in [line, label] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
            view.centerYAnchor.constraint(equalTo: centerYAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            line.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            label.leadingAnchor.constraint(equalTo: line.trailingAnchor, constant: 6),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}
