//
//  RecordingKeystrokeCaption.swift
//  BetterShot
//
//  Draws the shortcut caption. The studio preview and the exporter both call
//  this, so a caption looks the same in both.
//

import AppKit
import CoreGraphics
import CoreText
import Foundation
import SwiftUI

nonisolated enum KeystrokeCaptionDrawing {
    /// Draws into a bottom-up context. `cardRect` has a top-left origin inside a canvas of `canvasHeight`.
    static func draw(
        _ caption: KeystrokeCaptionFrame,
        look: KeystrokeCaptionLook,
        placement: RecordingKeystrokePlacement,
        cardRect: CGRect,
        canvasHeight: CGFloat,
        in context: CGContext
    ) {
        let metrics = KeystrokeCaptionMetrics(cardHeight: cardRect.height, size: look.size)
        let font = font(size: metrics.fontSize)
        let gray: CGFloat = look.style == .light ? 0 : 1
        let (modifierText, keyText) = KeystrokeCaptionMetrics.text(for: caption)

        let text = NSMutableAttributedString()
        if !modifierText.isEmpty {
            text.append(NSAttributedString(string: modifierText, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String):
                    CGColor(gray: gray, alpha: KeystrokeCaptionMetrics.modifierAlpha)
            ]))
        }
        text.append(NSAttributedString(string: keyText, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String):
                CGColor(gray: gray, alpha: 1)
        ]))

        let line = CTLineCreateWithAttributedString(text)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let textWidth = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        guard textWidth > 0 else { return }

        let pillSize = CGSize(
            width: textWidth + metrics.paddingHorizontal * 2,
            height: ascent + descent + metrics.paddingVertical * 2
        )
        let origin = metrics.pillOrigin(pillSize: pillSize, cardRect: cardRect, placement: placement)
        let pillRect = CGRect(
            x: origin.x,
            y: canvasHeight - origin.y - pillSize.height,
            width: pillSize.width,
            height: pillSize.height
        )

        context.saveGState()
        context.setAlpha(CGFloat(caption.opacity))
        context.translateBy(x: pillRect.midX, y: pillRect.midY)
        context.scaleBy(x: CGFloat(caption.scale), y: CGFloat(caption.scale))
        context.translateBy(x: -pillRect.midX, y: -pillRect.midY)

        let radius = min(metrics.cornerRadius, pillRect.height / 2)
        let pill = CGPath(roundedRect: pillRect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        context.addPath(pill)
        switch look.style {
        case .dark, .light:
            context.setFillColor(CGColor(gray: 1 - gray, alpha: look.style == .dark ? 0.62 : 0.88))
            context.fillPath()
        case .outline:
            // Nothing covers the footage, so a dark edge keeps the white readable on a light screen.
            context.setShadow(offset: .zero, blur: metrics.fontSize * 0.3, color: CGColor(gray: 0, alpha: 0.9))
            context.setStrokeColor(CGColor(gray: 1, alpha: 1))
            context.setLineWidth(metrics.fontSize * 0.09)
            context.strokePath()
        }

        context.textMatrix = .identity
        context.textPosition = CGPoint(
            x: pillRect.minX + metrics.paddingHorizontal,
            y: pillRect.midY - (ascent - descent) / 2
        )
        CTLineDraw(line, context)
        context.restoreGState()
    }

    static func font(size: CGFloat) -> CTFont {
        let descriptor = NSFont.systemFont(ofSize: size, weight: .semibold).fontDescriptor
        let rounded = descriptor.withDesign(.rounded) ?? descriptor
        return CTFontCreateWithFontDescriptor(rounded as CTFontDescriptor, size, nil)
    }
}

/// The caption over the studio's video card.
struct StudioKeystrokeCaptionView: View {
    let caption: KeystrokeCaptionFrame
    let look: KeystrokeCaptionLook
    let placement: RecordingKeystrokePlacement

    var body: some View {
        Canvas { context, size in
            context.withCGContext { cgContext in
                // SwiftUI hands over a context with its origin at the top.
                cgContext.translateBy(x: 0, y: size.height)
                cgContext.scaleBy(x: 1, y: -1)
                KeystrokeCaptionDrawing.draw(
                    caption, look: look, placement: placement,
                    cardRect: CGRect(origin: .zero, size: size), canvasHeight: size.height, in: cgContext
                )
            }
        }
        .allowsHitTesting(false)
    }
}
