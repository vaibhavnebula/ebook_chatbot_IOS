import UIKit
import SwiftMath
import WebKit

// MARK: - Segment Types
enum ContentSegment {
    case plain(String)
    case bold(String)
    case italic(String)
    case formula(String, isBlock: Bool)
    case mermaid(String)
}

// MARK: - Custom Cell with Image Support
class MathRichTextCell: UITableViewCell {
    
    private let contentStack = UIStackView()
    private let bubbleView = UIView()
    private let mermaidRenderer = MermaidRenderer()
    
    // Image support
    private let messageImageView: UIImageView = {
        let iv = UIImageView()
        iv.contentMode = .scaleAspectFill
        iv.clipsToBounds = true
        iv.layer.cornerRadius = 8
        iv.translatesAutoresizingMaskIntoConstraints = false
        iv.isHidden = true
        return iv
    }()
    
    // Track constraints for dynamic layout
    private var bubbleWidthConstraint: NSLayoutConstraint?
    private var bubbleHorizontalConstraint: NSLayoutConstraint?
    private var imageHeightConstraint: NSLayoutConstraint?
    
    //  NEW: Track image horizontal constraints
    private var imageLeadingConstraint: NSLayoutConstraint?
    private var imageTrailingConstraint: NSLayoutConstraint?
    private var imageCenterXConstraint: NSLayoutConstraint?
    
    //  CRITICAL FIX: Two separate top constraints for bubble (toggle based on image presence)
    private var bubbleTopToContentConstraint: NSLayoutConstraint?
    private var bubbleTopToImageConstraint: NSLayoutConstraint?
    
    
    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        setupUI()
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    private func setupUI() {
        selectionStyle = .none
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        
        // Bubble styling
        bubbleView.layer.cornerRadius = 16
        bubbleView.clipsToBounds = true
        
        // Content stack inside bubble
        contentStack.axis = .vertical
        contentStack.spacing = 6
        contentStack.alignment = .leading
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        bubbleView.addSubview(contentStack)
        
        // Add image view ABOVE the bubble
        contentView.addSubview(messageImageView)
        
        bubbleView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(bubbleView)
        
        // Width constraint (max 80% of screen)
        bubbleWidthConstraint = bubbleView.widthAnchor.constraint(
            lessThanOrEqualTo: contentView.widthAnchor,
            multiplier: 0.80
        )
        bubbleWidthConstraint?.isActive = true
        
        // Image height constraint
        imageHeightConstraint = messageImageView.heightAnchor.constraint(equalToConstant: 120)
        
        // Image horizontal constraints
        imageLeadingConstraint = messageImageView.leadingAnchor.constraint(
            equalTo: contentView.leadingAnchor, constant: 16
        )
        imageTrailingConstraint = messageImageView.trailingAnchor.constraint(
            equalTo: contentView.trailingAnchor, constant: -16
        )
        imageCenterXConstraint = messageImageView.centerXAnchor.constraint(
            equalTo: contentView.centerXAnchor
        )
        
        //  CRITICAL: Create BOTH top constraints for bubble (activate only one at a time)
        bubbleTopToContentConstraint = bubbleView.topAnchor.constraint(
            equalTo: contentView.topAnchor, constant: 8
        )
        bubbleTopToImageConstraint = bubbleView.topAnchor.constraint(
            equalTo: messageImageView.bottomAnchor, constant: 8  // Gap below image
        )
        
        NSLayoutConstraint.activate([
            // Bubble bottom & horizontal (always active)
            bubbleView.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -8),
            
            // Content stack inside bubble
            contentStack.topAnchor.constraint(equalTo: bubbleView.topAnchor, constant: 12),
            contentStack.bottomAnchor.constraint(equalTo: bubbleView.bottomAnchor, constant: -12),
            contentStack.leadingAnchor.constraint(equalTo: bubbleView.leadingAnchor, constant: 16),
            contentStack.trailingAnchor.constraint(equalTo: bubbleView.trailingAnchor, constant: -16),
            
            // Image view positioning (always active except horizontal)
            messageImageView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 8),
            imageHeightConstraint!,
            imageCenterXConstraint!,  // Default: centered
            
            // Image width
            messageImageView.widthAnchor.constraint(
                lessThanOrEqualTo: contentView.widthAnchor,
                multiplier: 0.40
            ),
            
            // Activate ONLY the "no image" constraint by default
            bubbleTopToContentConstraint!
        ])
    }
    
    func configure(for message: ChatMessage) {
        // Reset bubble horizontal constraint
        bubbleHorizontalConstraint?.isActive = false
        
        // Style bubble based on role
        bubbleView.backgroundColor = message.role == .user
            ? UIColor.systemBlue.withAlphaComponent(0.15)
            : UIColor.secondarySystemBackground
        
        // Align bubble
        if message.role == .user {
            bubbleHorizontalConstraint = bubbleView.trailingAnchor.constraint(
                equalTo: contentView.trailingAnchor,
                constant: -16
            )
            contentStack.alignment = .trailing
        } else {
            bubbleHorizontalConstraint = bubbleView.leadingAnchor.constraint(
                equalTo: contentView.leadingAnchor,
                constant: 16
            )
            contentStack.alignment = .leading
        }
        bubbleHorizontalConstraint?.isActive = true
        
        //  Handle image display with proper constraint toggling
        if message.hasImage, let imageData = message.imageData, let image = UIImage(data: imageData) {
            // Show image
            messageImageView.image = image
            messageImageView.isHidden = false
            
            // Toggle bubble top constraint: anchor to image bottom
            bubbleTopToContentConstraint?.isActive = false
            bubbleTopToImageConstraint?.isActive = true
            
            //  Reset image horizontal constraints
            imageLeadingConstraint?.isActive = false
            imageTrailingConstraint?.isActive = false
            imageCenterXConstraint?.isActive = false
            
            //  Align image with bubble based on role
            if message.role == .user {
                imageTrailingConstraint?.isActive = true   // Right-align for user
            } else {
                imageLeadingConstraint?.isActive = true    // Left-align for assistant
            }
            
            // Activate height
            imageHeightConstraint?.isActive = true
            
        } else {
            // Hide image
            messageImageView.image = nil
            messageImageView.isHidden = true
            
            // Toggle bubble top constraint: anchor to content top
            bubbleTopToImageConstraint?.isActive = false
            bubbleTopToContentConstraint?.isActive = true
            
            // Deactivate image height
            imageHeightConstraint?.isActive = false
        }
        
        // Parse and render text content
        renderSegments(parseSegments(from: message.text))
    }
    
    private func parseSegments(from text: String) -> [ContentSegment] {
        guard !text.isEmpty else { return [] }

        var segments: [ContentSegment] = []
        var remaining = text
        
        let mermaidRegex = try! NSRegularExpression(
            pattern: #"```mermaid\s*([\s\S]*?)```"#,
            options: []
        )
        
        while let match = mermaidRegex.firstMatch(
            in: remaining,
            range: NSRange(remaining.startIndex..., in: remaining)
        ) {

            let fullRange = match.range(at: 0)
            let contentRange = match.range(at: 1)

            guard
                let full = Range(fullRange, in: remaining),
                let content = Range(contentRange, in: remaining)
            else { break }

            let prefix = String(remaining[..<full.lowerBound])
            if !prefix.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                segments.append(.plain(prefix))
            }

            let mermaidCode = String(remaining[content])
            segments.append(.mermaid(mermaidCode))
            print("Mermaid detected:", mermaidCode)

            remaining = String(remaining[full.upperBound...])
        }

        // Block LaTeX: $$ ... $$
        let blockRegex = try! NSRegularExpression(
            pattern: #"\$\$(.+?)\$\$"#,
            options: [.dotMatchesLineSeparators]
        )

        while let match = blockRegex.firstMatch(
            in: remaining,
            range: NSRange(remaining.startIndex..., in: remaining)
        ) {
            let fullRange = match.range(at: 0)
            let contentRange = match.range(at: 1)

            guard
                let full = Range(fullRange, in: remaining),
                let content = Range(contentRange, in: remaining)
            else { break }

            let prefix = String(remaining[..<full.lowerBound])
            if !prefix.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                segments.append(.plain(prefix))
            }

            segments.append(.formula(String(remaining[content]), isBlock: true))
            remaining = String(remaining[full.upperBound...])
        }

        // Inline patterns
        let patterns: [(NSRegularExpression, (String) -> ContentSegment)] = [
            (try! NSRegularExpression(pattern: #"\$(.+?)\$"#), { .formula($0, isBlock: false) }),
            (try! NSRegularExpression(pattern: #"(\*\*|__)(.+?)\1"#), { .bold($0) }),
            (try! NSRegularExpression(pattern: #"(\*|_)(.+?)\1"#), { .italic($0) })
        ]

        while !remaining.isEmpty {
            var bestMatch: (location: Int, length: Int, segment: ContentSegment)? = nil

            for (regex, factory) in patterns {
                guard let match = regex.firstMatch(
                    in: remaining,
                    range: NSRange(remaining.startIndex..., in: remaining)
                ) else { continue }

                let captureIndex = match.numberOfRanges > 2 ? 2 : 1
                let nsRange = match.range(at: captureIndex)

                guard
                    nsRange.location != NSNotFound,
                    let range = Range(nsRange, in: remaining)
                else { continue }

                if bestMatch == nil || match.range.location < bestMatch!.location {
                    bestMatch = (
                        match.range.location,
                        match.range.length,
                        factory(String(remaining[range]))
                    )
                }
            }

            if let match = bestMatch {
                let prefixEnd = remaining.index(remaining.startIndex, offsetBy: match.location)
                let prefix = String(remaining[..<prefixEnd])
                if !prefix.isEmpty {
                    segments.append(.plain(prefix))
                }

                segments.append(match.segment)

                let afterIndex = remaining.index(remaining.startIndex, offsetBy: match.location + match.length)
                remaining = String(remaining[afterIndex...])
            } else {
                segments.append(.plain(remaining))
                break
            }
        }

        return segments.filter {
            if case .plain(let text) = $0 {
                return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            return true
        }
    }
    
    private func renderSegments(_ segments: [ContentSegment]) {
        contentStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        
        for segment in segments {
            switch segment {
            case .plain(let text):
                addPlainText(text)
            case .bold(let text):
                addAttributedText(text, attributes: [.font: UIFont.boldSystemFont(ofSize: 16)])
            case .italic(let text):
                addAttributedText(text, attributes: [.font: UIFont.italicSystemFont(ofSize: 16)])
            case .formula(let latex, let isBlock):
                addFormula(latex, isBlock: isBlock)
            case .mermaid(let code):
                addMermaidDiagram(code)
            }
        }
    }
    
    private func addMermaidDiagram(_ code: String) {
        
        print("rendering mermaid diagram")

        let imageView = UIImageView()
        imageView.contentMode = .scaleAspectFit
        imageView.clipsToBounds = true
        imageView.translatesAutoresizingMaskIntoConstraints = false

        contentStack.addArrangedSubview(imageView)

        NSLayoutConstraint.activate([
            imageView.heightAnchor.constraint(equalToConstant: 220)
//            imageView.heightAnchor.constraint(lessThanOrEqualToConstant: 220)
        ])

        mermaidRenderer.render(mermaidCode: code) { image in

            DispatchQueue.main.async {
                imageView.image = image
            }

        }
    }
    
    private func addPlainText(_ text: String) {
        let textView = UITextView()
        textView.text = text
        textView.font = .systemFont(ofSize: 16)
        textView.textColor = .label
        textView.backgroundColor = .clear
        textView.isEditable = false
        textView.isSelectable = true
        textView.isScrollEnabled = false
        textView.textContainerInset = .zero
        textView.textContainer.lineFragmentPadding = 0

        contentStack.addArrangedSubview(textView)
    }
    
    private func addAttributedText(_ text: String, attributes: [NSAttributedString.Key: Any]) {
        
        let attributed = NSMutableAttributedString(string: text)
        attributed.addAttributes(attributes, range: NSRange(location: 0, length: attributed.length))
        
        let textView = UITextView()
        textView.attributedText = attributed
        textView.backgroundColor = .clear
        
        textView.isEditable = false
        textView.isSelectable = true
        textView.isScrollEnabled = false
        
        textView.textContainerInset = .zero
        textView.textContainer.lineFragmentPadding = 0
        
        contentStack.addArrangedSubview(textView)
    }
    
    private func addFormula(_ latex: String, isBlock: Bool) {
        let formulaView = MTMathUILabel()
        formulaView.latex = latex
        formulaView.fontSize = isBlock ? 22 : 16
        formulaView.textAlignment = isBlock ? .center : .left
        formulaView.textColor = .label
        formulaView.translatesAutoresizingMaskIntoConstraints = false
        
        if isBlock {
            let container = UIView()
            container.backgroundColor = UIColor.systemGray6
            container.layer.cornerRadius = 8
            container.clipsToBounds = true
            container.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(formulaView)
            
            NSLayoutConstraint.activate([
                formulaView.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
                formulaView.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -12),
                formulaView.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
                formulaView.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12)
            ])
            
            contentStack.addArrangedSubview(container)
        } else {
            contentStack.addArrangedSubview(formulaView)
        }
    }
}
