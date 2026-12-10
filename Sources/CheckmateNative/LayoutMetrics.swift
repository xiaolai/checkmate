import AppKit
import SwiftUI

/// Centralized layout, spacing, corner-radius, control, and sheet dimension tokens.
/// Views reference these semantic tokens instead of scattering numeric literals across SwiftUI layouts.
struct Metrics {
    static let promotionIconSize:CGFloat=24
    /// The lesson and review progress line: the system accent at a height that reads as progress (D-26).
    static let captionStripHeight:CGFloat=42,playbackLineHeight:CGFloat=4,turnIndicatorSize:CGFloat=12,turnIndicatorOutline:CGFloat=1
    static let core:CGFloat=780,minimum:CGFloat=600,minimumFitted:CGFloat=320,left:CGFloat=216,right:CGFloat=320,header:CGFloat=52
    static let practiceIndent:CGFloat=16
    static let lessonInspectionMinimum:CGFloat=120,lessonInspectionMaximum:CGFloat=220
    static let mascotSize:CGFloat=72,settingsDetailMinimum:CGFloat=480,settingsFormMinimumHeight:CGFloat=380
    /// The spacing scale, smallest first: views name a step instead of repeating its number (D-25).
    static let microGap:CGFloat=2
    static let hairlineGap:CGFloat=3
    static let tightGap:CGFloat=4
    static let compactGap:CGFloat=6
    static let smallGap:CGFloat=8
    static let controlHorizontalPadding:CGFloat=10
    static let cardPadding:CGFloat=12
    static let panelPadding:CGFloat=14
    static let padding:CGFloat=16
    static let diagnosticsPadding:CGFloat=18
    static let sectionGap:CGFloat=20
    static let boardMargin:CGFloat=20
    static let sheetPadding:CGFloat=20
    static let sheetGenerousPadding:CGFloat=30
    static let coordinateSize:CGFloat=11

    /// Row & control padding/indent tokens.
    static let rowVerticalPadding:CGFloat=6
    static let paletteRowVerticalPadding:CGFloat=7
    static let barButtonHorizontalPadding:CGFloat=8
    static let barButtonMinHeight:CGFloat=28
    static let iconColumnWidth:CGFloat=32
    static let variationBaseIndent:CGFloat=26
    static let variationDepthIndent:CGFloat=12
    static let ideaIndent:CGFloat=38

    /// Corner radius scale.
    static let chipRadius:CGFloat=3
    static let subtleRadius:CGFloat=4
    static let compactRadius:CGFloat=6
    static let cornerRadius:CGFloat=8
    static let cardRadius:CGFloat=10
    static let panelRadius:CGFloat=12
    static let bannerRadius:CGFloat=14
    static let islandRadius:CGFloat=16
    static let boardArrowCornerRatio:CGFloat=0.20

    /// Component sizes.
    static let button:CGFloat=32
    static let thumbnailDefaultSize:CGFloat=96
    static let thumbnailMomentSize:CGFloat=88
    static let thumbnailLessonSize:CGFloat=72
    static let thumbnailQueueSize:CGFloat=48
    static let promotionPieceSize:CGFloat=52
    static let islandPieceSize:CGFloat=54
    static let arcadePieceSize:CGFloat=36
    static let packIconSize:CGFloat=24
    static let packDropDash:CGFloat=6
    static let packDropDashGap:CGFloat=4
    static let packDropLineWidth:CGFloat=1.5
    static let packDropMinHeight:CGFloat=68

    /// Window & sheet dimensions.
    /// Drawers open and close at their own pace, apart from the learner's piece speed (D-27); Reduce Motion makes it 0.
    static let drawerAnimation=0.3,frameInterval=1.0/60
    static let settingsWidth:CGFloat=780,settingsHeight:CGFloat=560,settingsSidebar:CGFloat=190
    static let settingsMinWidth:CGFloat=680,settingsMinHeight:CGFloat=460

    static let paletteMinWidth:CGFloat=480,paletteIdealWidth:CGFloat=540,paletteMinHeight:CGFloat=320,paletteIdealHeight:CGFloat=380
    static let profileSheetMinWidth:CGFloat=400,profileSheetIdealWidth:CGFloat=440,profileSheetMinHeight:CGFloat=300,profileSheetIdealHeight:CGFloat=400
    static let networkHostMinWidth:CGFloat=380,networkHostIdealWidth:CGFloat=440,networkHostMinHeight:CGFloat=340,networkHostIdealHeight:CGFloat=440
    static let dailySheetMinWidth:CGFloat=380,dailySheetIdealWidth:CGFloat=420,dailySheetMinHeight:CGFloat=460,dailySheetIdealHeight:CGFloat=500
    static let reviewPracticeMinWidth:CGFloat=340,reviewPracticeIdealWidth:CGFloat=380,reviewPracticeMinHeight:CGFloat=260,reviewPracticeIdealHeight:CGFloat=300
    static let playSheetMinWidth:CGFloat=360,playSheetIdealWidth:CGFloat=380,playSheetMinHeight:CGFloat=260,playSheetIdealHeight:CGFloat=290
}

/// WCAG AA contrast helper for body/caption text and icons rendered on an accent or themed solid background.
/// Picks black or white by higher contrast ratio (crossover luminance ≈ 0.1791), guaranteeing ≥ 4.58:1 on every color.
enum AccentContrast {
    static func usesDarkText(onLinearRed red:Double,green:Double,blue:Double)->Bool {
        let luminance=0.2126*red+0.7152*green+0.0722*blue
        let contrastWithWhite=1.05/(luminance+0.05)
        let contrastWithBlack=(luminance+0.05)/0.05
        return contrastWithBlack>=contrastWithWhite
    }

    static func foreground(for fill:Color = .accentColor,in environment:EnvironmentValues)->Color {
        let resolved=fill.resolve(in:environment)
        return usesDarkText(
            onLinearRed:Double(resolved.linearRed),
            green:Double(resolved.linearGreen),
            blue:Double(resolved.linearBlue)
        ) ? .black:.white
    }

    /// Secondary text on an accent background stays at full contrast so small captions still clear WCAG AA 4.5:1.
    static func secondaryForeground(for fill:Color = .accentColor,in environment:EnvironmentValues)->Color {
        foreground(for:fill,in:environment)
    }

    static func badgeFill(for fill:Color = .accentColor,in environment:EnvironmentValues)->Color {
        foreground(for:fill,in:environment).opacity(0.18)
    }
}

/// Shared hover/press/focus-aware card button style for interactive rows and tiles without hand-rolled `.buttonStyle(.plain)` slabs.
struct AdaptiveCardButtonStyle:ButtonStyle {
    var cornerRadius:CGFloat=Metrics.cornerRadius
    var fill:Color=Color(nsColor:.controlBackgroundColor)
    var border:Color?=nil
    var borderWidth:CGFloat=1

    func makeBody(configuration:Configuration)->some View {
        AdaptiveCardButtonBody(
            configuration:configuration,
            cornerRadius:cornerRadius,
            fill:fill,
            border:border,
            borderWidth:borderWidth
        )
    }
}

private struct AdaptiveCardButtonBody:View {
    let configuration:ButtonStyleConfiguration
    let cornerRadius:CGFloat
    let fill:Color
    let border:Color?
    let borderWidth:CGFloat
    @Environment(\.isEnabled) private var enabled
    @Environment(\.isFocused) private var focused
    @State private var hovered=false

    var body:some View {
        let activeHover=enabled && hovered
        let activePress=enabled && configuration.isPressed
        let activeFocus=enabled && focused
        configuration.label
            .background(
                RoundedRectangle(cornerRadius:cornerRadius)
                    .fill(fill)
            )
            .overlay(
                RoundedRectangle(cornerRadius:cornerRadius)
                    .fill(Color.primary.opacity(activePress ? 0.08:(activeHover ? 0.04:0)))
                    .allowsHitTesting(false)
            )
            .overlay(
                RoundedRectangle(cornerRadius:cornerRadius)
                    .strokeBorder(
                        activeFocus ? Color.accentColor:(border ?? Color(nsColor:.separatorColor).opacity(activeHover ? 0.8:0.45)),
                        lineWidth:activeFocus ? 2:borderWidth
                    )
                    .allowsHitTesting(false)
            )
            .contentShape(RoundedRectangle(cornerRadius:cornerRadius))
            .onHover {hovered=$0}
    }
}

/// Shared hover/press/focus-aware selection pill style with WCAG AA contrast on macOS accent colors.
struct AccentPillButtonStyle:ButtonStyle {
    let selected:Bool
    @Environment(\.self) private var environment

    func makeBody(configuration:Configuration)->some View {
        AccentPillButtonBody(
            configuration:configuration,
            selected:selected,
            selectedForeground:AccentContrast.foreground(in:environment)
        )
    }
}

private struct AccentPillButtonBody:View {
    let configuration:ButtonStyleConfiguration
    let selected:Bool
    let selectedForeground:Color
    @Environment(\.isEnabled) private var enabled
    @Environment(\.isFocused) private var focused
    @State private var hovered=false

    var body:some View {
        let activeHover=enabled && hovered
        let activePress=enabled && configuration.isPressed
        let activeFocus=enabled && focused
        configuration.label
            .foregroundStyle(!enabled ? Color(nsColor:.disabledControlTextColor):(selected ? selectedForeground:Color.primary))
            .padding(.horizontal,Metrics.controlHorizontalPadding)
            .padding(.vertical,Metrics.rowVerticalPadding)
            .background(
                Capsule().fill(
                    selected
                        ? Color.accentColor
                        : Color(nsColor:.controlBackgroundColor)
                )
            )
            .overlay(
                Capsule()
                    .fill(Color.primary.opacity(activePress ? 0.10:(activeHover && !selected ? 0.05:0)))
                    .allowsHitTesting(false)
            )
            .overlay(
                Capsule()
                    .strokeBorder(
                        activeFocus ? Color.accentColor:(selected ? Color.clear:Color(nsColor:.separatorColor).opacity(0.6)),
                        lineWidth:activeFocus ? 2:0.5
                    )
                    .allowsHitTesting(false)
            )
            .contentShape(Capsule())
            .onHover {hovered=$0}
    }
}

extension View {
    /// macOS 26+ soft vertical scroll edge transitions beneath toolbars and bottom chrome.
    @ViewBuilder func softVerticalScrollEdge()->some View {
        if #available(macOS 26,*) {
            self.scrollEdgeEffectStyle(.soft,for:.vertical)
        } else {
            self
        }
    }
}
