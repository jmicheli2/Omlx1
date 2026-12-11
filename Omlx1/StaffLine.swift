//
//  StaffLine.swift
//  Omlx1
//
//  Created by Jacques Micheli on 06/12/2026.
//

import SwiftUI

/// One note on the staff. `diatonicStep` counts diatonic steps upward
/// from the bottom staff line. In treble clef the lines bottom-to-top
/// are E4, G4, B4, D5, F5, so the steps map as:
/// A4 = 3 (2nd space), B4 = 4 (middle line), C5 = 5, D5 = 6 (4th line),
/// E5 = 7, F5 = 8 (top line), G5 = 9 (space above the top line), so a
/// ledger line is needed only from A5 = 10 upward.
private struct ScoredNote {
    let name: String
    let diatonicStep: Int
}


/// A simple five-line music staff showing the notes A, B, C, D, E, F, G
/// as an ascending scale in the treble clef, drawn with SwiftUI Canvas.
struct StaffLineView: View {
    private let notes: [ScoredNote] = [
        .init(name: "A", diatonicStep: 3),
        .init(name: "B", diatonicStep: 4),
        .init(name: "C", diatonicStep: 5),
        .init(name: "D", diatonicStep: 6),
        .init(name: "E", diatonicStep: 7),
        .init(name: "F", diatonicStep: 8),
        .init(name: "G", diatonicStep: 9),
    ]

    var body: some View {
        StaffCanvas(notes: notes)
            .padding()
            .navigationTitle("Music Staff")
    }
}

private struct StaffCanvas: View {
    let notes: [ScoredNote]

    var body: some View {
        Canvas { context, size in
            // Derive the spacing from both dimensions so the staff and the
            // seven notes always fit, then center the staff vertically.
            // 8.5 spacings tall: 1.5 above the staff, 4 for the staff, and
            // 3 below for the down stems (B4's reaches 1.5) plus labels.
            let spacing = min(size.height / 8.5, size.width / 13)
            let yOffset = (size.height - spacing * 8.5) / 2
            let topY = yOffset + spacing * 1.5     // room above for ledgers
            let bottomY = topY + spacing * 4
            let half = spacing / 2

            // Five staff lines.
            for line in 0..<5 {
                let y = topY + CGFloat(line) * spacing
                var path = Path()
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: size.width, y: y))
                context.stroke(path, with: .color(.primary), lineWidth: 1.5)
            }

            // Treble clef glyph (U+1D11E), centered on the middle line.
            let clef = context.resolve(
                Text("𝄞").font(.system(size: spacing * 4.5))
            )
            context.draw(clef, at: CGPoint(x: spacing * 2.2, y: topY + spacing * 2))

            // Notes, evenly distributed to the right of the clef.
            let leftInset = spacing * 5
            let usable = size.width - leftInset - spacing
            let stepX = usable / CGFloat(notes.count)

            for (index, note) in notes.enumerated() {
                let x = leftInset + stepX * (CGFloat(index) + 0.5)
                let y = bottomY - CGFloat(note.diatonicStep) * half
                drawNote(in: &context,
                         at: CGPoint(x: x, y: y),
                         diatonicStep: note.diatonicStep,
                         spacing: spacing)

                // Letter label below the staff, clear of the longest down
                // stem (B4's ends 1.5 spacings below the bottom line).
                let label = context.resolve(
                    Text(note.name)
                        .font(.system(size: spacing * 0.9, weight: .medium))
                        .foregroundStyle(.secondary)
                )
                context.draw(label, at: CGPoint(x: x, y: bottomY + spacing * 2.3))
            }
        }
        .frame(minHeight: 220)
        .accessibilityElement()
        .accessibilityLabel("Music staff")
        .accessibilityValue("An ascending A to G scale in treble clef: A, B, C, D, E, F, G")
    }

    private func drawNote(in context: inout GraphicsContext,
                          at point: CGPoint,
                          diatonicStep: Int,
                          spacing: CGFloat) {
        let headWidth = spacing * 0.42
        let headHeight = spacing * 0.30

        // Note head (filled ellipse).
        let head = Path(ellipseIn: CGRect(x: point.x - headWidth,
                                          y: point.y - headHeight,
                                          width: headWidth * 2,
                                          height: headHeight * 2))
        context.fill(head, with: .color(.primary))

        // Ledger line only for notes at or above A5 (diatonicStep 10);
        // G5 sits in the space above the staff and needs none.
        if diatonicStep >= 10 {
            var ledger = Path()
            ledger.move(to: CGPoint(x: point.x - headWidth * 1.6, y: point.y))
            ledger.addLine(to: CGPoint(x: point.x + headWidth * 1.6, y: point.y))
            context.stroke(ledger, with: .color(.primary), lineWidth: 1.5)
        }

        // Stem: up for notes below the middle line (B4 = step 4), down on or
        // above it. Compared by step, not by y: the two y values for the
        // middle line are computed differently and can differ by rounding.
        let stemUp = diatonicStep < 4
        let stemLength = spacing * 3.5
        var stem = Path()
        if stemUp {
            stem.move(to: CGPoint(x: point.x + headWidth, y: point.y))
            stem.addLine(to: CGPoint(x: point.x + headWidth, y: point.y - stemLength))
        } else {
            stem.move(to: CGPoint(x: point.x - headWidth, y: point.y))
            stem.addLine(to: CGPoint(x: point.x - headWidth, y: point.y + stemLength))
        }
        context.stroke(stem, with: .color(.primary), lineWidth: 2)
    }
}

#Preview {
    NavigationStack {
        StaffLineView()
    }
}
