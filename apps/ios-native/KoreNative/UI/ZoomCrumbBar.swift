import UIKit

/// The zoom's way back: the path above the block as tappable crumbs, in one
/// glass capsule that scrolls when the path is long (Tauri's breadcrumb).
final class ZoomCrumbBar: UIView {
    private let glass = UIVisualEffectView(effect: UIGlassEffect())
    private let scroll = UIScrollView()
    private let stack = UIStackView()

    init(crumbs: [(title: String, go: () -> Void)]) {
        super.init(frame: .zero)
        glass.cornerConfiguration = .capsule()
        addSubview(glass)
        scroll.showsHorizontalScrollIndicator = false
        glass.contentView.addSubview(scroll)
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 0
        scroll.addSubview(stack)
        let back = UIImageView(image: UIImage.kore("ChevronLeft", size: 18))
        back.tintColor = Tokens.text
        stack.addArrangedSubview(back)
        stack.setCustomSpacing(Tokens.space1, after: back)
        for (index, crumb) in crumbs.enumerated() {
            if index > 0 {
                let sep = UILabel()
                sep.text = "\u{203A}"
                sep.font = .systemFont(ofSize: 15)
                sep.textColor = Tokens.textMuted
                stack.addArrangedSubview(sep)
            }
            var config = UIButton.Configuration.plain()
            config.title = crumb.title
            config.baseForegroundColor = Tokens.text
            config.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: Tokens.space2, bottom: 0, trailing: Tokens.space2)
            let button = UIButton(configuration: config)
            button.titleLabel?.lineBreakMode = .byTruncatingTail
            button.accessibilityLabel = "Back to \(crumb.title)"
            button.addAction(UIAction { _ in crumb.go() }, for: .touchUpInside)
            stack.addArrangedSubview(button)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    private var contentWidth: CGFloat {
        stack.systemLayoutSizeFitting(CGSize(width: UIView.layoutFittingCompressedSize.width, height: 40)).width + 2 * Tokens.space3
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize { CGSize(width: contentWidth, height: 40) }

    override func layoutSubviews() {
        super.layoutSubviews()
        glass.frame = bounds
        scroll.frame = glass.bounds
        let width = stack.systemLayoutSizeFitting(CGSize(width: UIView.layoutFittingCompressedSize.width, height: 40)).width
        stack.frame = CGRect(x: Tokens.space3, y: 0, width: width, height: bounds.height)
        scroll.contentSize = CGSize(width: width + 2 * Tokens.space3, height: bounds.height)
    }
}
