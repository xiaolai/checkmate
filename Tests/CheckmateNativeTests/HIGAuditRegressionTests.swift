import XCTest
import AppKit
import SwiftUI
@testable import CheckmateNative
@testable import CheckmateCore

@MainActor
final class HIGAuditRegressionTests:XCTestCase {

    // MARK: - P1: AccentContrast WCAG AA 4.5:1 for body & caption text

    func testAccentContrastGuaranteesWCAGAAForSmallTextOnAllSystemAccents() {
        // Linear sRGB approximations of macOS system accents (Blue, Yellow, Orange, Green, Graphite light/dark, Purple, Red)
        let samples:[(name:String,r:Double,g:Double,b:Double,expectDark:Bool)]=[
            ("Blue #007AFF",0.0,0.195,1.0,true),
            ("Yellow #FFCC00",1.0,0.604,0.0,true),
            ("Orange #FF8D28",1.0,0.266,0.021,true),
            ("Green #34C759",0.034,0.571,0.099,true),
            ("Graphite Light #8E8E93",0.270,0.270,0.292,true),
            ("Graphite Dark #98989D",0.314,0.314,0.337,true),
            ("Deep Purple",0.235,0.030,0.420,false),
            ("Dark Indigo",0.050,0.040,0.250,false)
        ]
        for sample in samples {
            let dark=AccentContrast.usesDarkText(onLinearRed:sample.r,green:sample.g,blue:sample.b)
            XCTAssertEqual(dark,sample.expectDark,"Expected dark=\(sample.expectDark) for \(sample.name)")
            let luminance=0.2126*sample.r+0.7152*sample.g+0.0722*sample.b
            let chosenContrast=dark ? (luminance+0.05)/0.05:1.05/(luminance+0.05)
            XCTAssertGreaterThanOrEqual(chosenContrast,4.5,"\(sample.name) contrast \(chosenContrast) fell under WCAG AA 4.5:1")
        }
    }

    func testAccentContrastSecondaryForegroundPreservesFullContrast() {
        let env=EnvironmentValues()
        XCTAssertEqual(
            AccentContrast.secondaryForeground(for:.blue,in:env),
            AccentContrast.foreground(for:.blue,in:env)
        )
    }

    // MARK: - P1: LessonSettingsPane stale-selection & closed-window confirmation guard

    func testLessonConfirmationSnapshotRejectsSelectionDriftAndClosedWindow() {
        let initial=LessonSettingsPane.ConfirmationSnapshot(
            language:"es",voice:"cedar",allLessons:true,selectedLesson:0,clip:0
        )
        XCTAssertTrue(
            LessonSettingsPane.ConfirmationSnapshot.isValid(
                initial,current:initial,requireSelectionMatch:true,windowOpen:true
            )
        )
        // Closed Settings window must always reject confirmation
        XCTAssertFalse(
            LessonSettingsPane.ConfirmationSnapshot.isValid(
                initial,current:initial,requireSelectionMatch:true,windowOpen:false
            )
        )
        XCTAssertFalse(
            LessonSettingsPane.ConfirmationSnapshot.isValid(
                initial,current:initial,requireSelectionMatch:false,windowOpen:false
            )
        )
        // Language change while sheet was open must be rejected
        let changedLanguage=LessonSettingsPane.ConfirmationSnapshot(
            language:"fr",voice:"cedar",allLessons:true,selectedLesson:0,clip:0
        )
        XCTAssertFalse(
            LessonSettingsPane.ConfirmationSnapshot.isValid(
                initial,current:changedLanguage,requireSelectionMatch:true,windowOpen:true
            )
        )
        // Voice, scope, lesson, and clip drift must all be rejected when selection-scoped
        let changedVoice=LessonSettingsPane.ConfirmationSnapshot(
            language:"es",voice:"marin",allLessons:true,selectedLesson:0,clip:0
        )
        let changedScope=LessonSettingsPane.ConfirmationSnapshot(
            language:"es",voice:"cedar",allLessons:false,selectedLesson:0,clip:0
        )
        let changedLesson=LessonSettingsPane.ConfirmationSnapshot(
            language:"es",voice:"cedar",allLessons:true,selectedLesson:2,clip:0
        )
        let changedClip=LessonSettingsPane.ConfirmationSnapshot(
            language:"es",voice:"cedar",allLessons:true,selectedLesson:0,clip:3
        )
        for drifted in [changedVoice,changedScope,changedLesson,changedClip] {
            XCTAssertFalse(
                LessonSettingsPane.ConfirmationSnapshot.isValid(
                    initial,current:drifted,requireSelectionMatch:true,windowOpen:true
                )
            )
        }
        // Selection-independent cleanup (purge outdated) still runs while window is open
        XCTAssertTrue(
            LessonSettingsPane.ConfirmationSnapshot.isValid(
                initial,current:changedLanguage,requireSelectionMatch:false,windowOpen:true
            )
        )
    }

    // MARK: - P2: Voice model display-name formatting

    func testVoiceModelDisplayNameFormatsRawSlugsCleanly() {
        XCTAssertEqual(VoiceSettingsContent.modelDisplayName("gpt-4o-realtime-preview"),"GPT 4o Realtime Preview")
        XCTAssertEqual(VoiceSettingsContent.modelDisplayName("gpt-5-mini"),"GPT 5 Mini")
        XCTAssertEqual(VoiceSettingsContent.modelDisplayName(""),"")
    }
}
