import SwiftUI
import CheckmateCore

/// Modal sheet triggered by the Play button: one human-language slider (Gentle to Strong)
/// mapping smoothly to 600...2600 without exposing engine names or rating numbers, a side choice,
/// and New Game.
struct PlaySheetView:View {
    @ObservedObject var model:PlaySheetModel
    @Environment(\.dismiss) private var dismiss

    var body:some View {
        VStack(alignment:.leading,spacing:Metrics.sectionGap) {
            HStack(spacing:Metrics.smallGap) {
                AppSymbol.play.image
                    .font(.title2)
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
                Text("Play a Game")
                    .sectionHeading(.title2.bold())
            }

            VStack(alignment:.leading,spacing:Metrics.smallGap) {
                HStack {
                    Text("Opponent Strength")
                        .font(.headline)
                    Spacer()
                    Text(verbatim:model.strengthLabel)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Color.accentColor)
                        .accessibilityIdentifier("play-sheet-strength-label")
                }

                Slider(value:$model.strengthNormalized,in:0...1) {
                    Text("Opponent Strength")
                } minimumValueLabel: {
                    Text("Gentle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } maximumValueLabel: {
                    Text("Strong")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .accessibilityValue(model.strengthLabel)
                .accessibilityIdentifier("play-sheet-strength-slider")
            }

            VStack(alignment:.leading,spacing:Metrics.smallGap) {
                Text("Your Side")
                    .font(.headline)
                Picker("Your Side",selection:$model.sideChoice) {
                    ForEach(PlaySideChoice.allCases) {choice in
                        Text(verbatim:choice.title).tag(choice)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityIdentifier("play-sheet-side-picker")
            }

            HStack {
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("play-sheet-cancel")

                Spacer()

                Button(UnifiedVerb.newGame.title) {
                    model.startNewGame()
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("play-sheet-new-game")
            }
        }
        .padding(Metrics.sectionGap)
        .frame(
            minWidth:Metrics.playSheetMinWidth,
            idealWidth:Metrics.playSheetIdealWidth,
            minHeight:Metrics.playSheetMinHeight,
            idealHeight:Metrics.playSheetIdealHeight
        )
        .accessibilityElement(children:.contain)
        .accessibilityIdentifier("play-sheet-view")
    }
}
