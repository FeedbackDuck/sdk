import SwiftUI

/// Inline Feedback Duck mono silhouette mark in a 512x512 coordinate space, rendered with even-odd fill.
struct FeedbackDuckMark: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        addHeadAndBillSubpath(to: &path)
        addBodyAndTailSubpath(to: &path)
        addEyeSubpath(to: &path)
        addWingSubpath(to: &path)

        let transform = CGAffineTransform(translationX: rect.minX, y: rect.minY)
            .scaledBy(x: rect.width / 512, y: rect.height / 512)
        return path.applying(transform)
    }

    private func addHeadAndBillSubpath(to path: inout Path) {
        path.move(to: CGPoint(x: 276, y: 54))
        path.addArc(
            center: CGPoint(x: 276.125068, y: 137.999907),
            radius: 84,
            startAngle: .degrees(-90.085308),
            endAngle: .degrees(-18.030469),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: 443, y: 112))
        path.addArc(
            center: CGPoint(x: 443, y: 145),
            radius: 33,
            startAngle: .degrees(-90),
            endAngle: .degrees(90),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: 360, y: 178))
    }

    private func addBodyAndTailSubpath(to path: inout Path) {
        path.addLine(to: CGPoint(x: 360, y: 296))
        path.addArc(
            center: CGPoint(x: 268, y: 296),
            radius: 92,
            startAngle: .degrees(0),
            endAngle: .degrees(90),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: 184, y: 388))
        path.addLine(to: CGPoint(x: 104, y: 440))
        path.addQuadCurve(to: CGPoint(x: 95, y: 434), control: CGPoint(x: 92, y: 447))
        path.addLine(to: CGPoint(x: 114, y: 385))
        path.addArc(
            center: CGPoint(x: 145.995704, y: 300.879402),
            radius: 90,
            startAngle: .degrees(110.824571),
            endAngle: .degrees(-179.440146),
            clockwise: false
        )
        path.addArc(
            center: CGPoint(x: 146, y: 300),
            radius: 90,
            startAngle: .degrees(180),
            endAngle: .degrees(-90),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: 192, y: 210))
        path.addLine(to: CGPoint(x: 192, y: 138))
        path.addArc(
            center: CGPoint(x: 276, y: 138),
            radius: 84,
            startAngle: .degrees(180),
            endAngle: .degrees(-90),
            clockwise: false
        )
        path.closeSubpath()
    }

    private func addEyeSubpath(to path: inout Path) {
        path.move(to: CGPoint(x: 292, y: 100))
        path.addArc(
            center: CGPoint(x: 292, y: 126),
            radius: 26,
            startAngle: .degrees(-90),
            endAngle: .degrees(90),
            clockwise: true
        )
        path.addArc(
            center: CGPoint(x: 292, y: 126),
            radius: 26,
            startAngle: .degrees(90),
            endAngle: .degrees(-90),
            clockwise: true
        )
        path.closeSubpath()
    }

    private func addWingSubpath(to path: inout Path) {
        path.move(to: CGPoint(x: 122, y: 278))
        path.addArc(
            center: CGPoint(x: 134, y: 268),
            radius: 15.620499,
            startAngle: .degrees(140.194429),
            endAngle: .degrees(-39.805571),
            clockwise: false
        )
        path.addQuadCurve(to: CGPoint(x: 268, y: 280), control: CGPoint(x: 192, y: 316))
        path.addArc(
            center: CGPoint(x: 274, y: 294),
            radius: 15.231546,
            startAngle: .degrees(-113.198591),
            endAngle: .degrees(66.801409),
            clockwise: false
        )
        path.addQuadCurve(to: CGPoint(x: 122, y: 278), control: CGPoint(x: 184, y: 352))
        path.closeSubpath()
    }
}

struct BrandingFooterView: View {
    let text: String
    let theme: FeedbackDuckTheme
    let mutedColor: Color
    @ScaledMetric(relativeTo: .footnote) private var footerFontSize: CGFloat = 13

    var body: some View {
        HStack(spacing: 6) {
            FeedbackDuckMark()
                .fill(mutedColor, style: FillStyle(eoFill: true))
                .frame(width: 14, height: 14)
                .accessibilityHidden(true)
            Text(text)
                .font(footerFont)
                .foregroundStyle(mutedColor)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("feedback.footer")
    }

    var footerFont: Font {
        if let family = theme.bodyFontFamily {
            return .custom(family, size: 13, relativeTo: .footnote)
        }
        if theme.bodyFont == .callout {
            return .system(size: footerFontSize)
        }
        return theme.bodyFont
    }
}
