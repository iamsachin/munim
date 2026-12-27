import UIKit

/// The voice's marks on a text: round shapes behind the words, close about the letters. The one on
/// the word slides along its line as the voice goes, and fades over to the next line, since a
/// slide across the page is in the way of reading.
@MainActor final class SaidMarks {
    private let sentence = CAShapeLayer()
    private let word = CALayer()
    /// The rest of a word that is parted between two lines.
    private let rest = CAShapeLayer()
    private var last: CGRect?

    /// Nothing is drawn while there are no words.
    func show(_ said: [CGRect], word parts: [CGRect], in color: UIColor, on view: UIView) {
        if sentence.superlayer !== view.layer {
            for layer in [rest, word, sentence] { view.layer.insertSublayer(layer, at: 0) }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sentence.fillColor = color.withAlphaComponent(0.18).cgColor
        sentence.path = Self.path(said)
        rest.fillColor = color.withAlphaComponent(0.42).cgColor
        rest.path = Self.path(Array(parts.dropFirst()))
        word.backgroundColor = color.withAlphaComponent(0.42).cgColor
        word.cornerCurve = .continuous
        CATransaction.commit()

        guard let to = parts.first.map(Self.round) else {
            word.isHidden = true
            last = nil
            return
        }
        guard to != last else { return }
        let from = word.isHidden ? nil : last
        last = to
        let slides = from.map { abs($0.midY - to.midY) < to.height / 2 } ?? false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        word.isHidden = false
        // From where it is on its way now, so that a quick voice does not make it jump.
        let now = word.presentation() ?? word
        let (position, bounds) = (now.position, now.bounds)
        word.removeAllAnimations()
        word.frame = to
        word.cornerRadius = Self.corner(to)
        if !UIAccessibility.isReduceMotionEnabled {
            if slides {
                for (key, value) in [("position", NSValue(cgPoint: position)), ("bounds", NSValue(cgRect: bounds))] {
                    let slide = CABasicAnimation(keyPath: key)
                    slide.fromValue = value
                    slide.duration = 0.16
                    slide.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    word.add(slide, forKey: key)
                }
            } else {
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 0
                fade.duration = 0.14
                word.add(fade, forKey: "opacity")
            }
        }
        CATransaction.commit()
    }

    func clear() {
        for layer in [rest, word, sentence] { layer.removeFromSuperlayer() }
        last = nil
        word.isHidden = true
    }

    private static func round(_ box: CGRect) -> CGRect { box.insetBy(dx: -2.5, dy: 0) }
    private static func corner(_ box: CGRect) -> CGFloat { min(7, box.height * 0.3) }

    private static func path(_ boxes: [CGRect]) -> CGPath {
        let path = CGMutablePath()
        for box in boxes.map(round) where box.width > 0 && box.height > 0 {
            let corner = min(corner(box), box.width / 2)
            path.addRoundedRect(in: box, cornerWidth: corner, cornerHeight: corner)
        }
        return path
    }
}
