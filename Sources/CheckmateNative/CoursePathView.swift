import SwiftUI
import CheckmateCore

/// Course place: a linear scrollable path grouped by chapter, each lesson rendered with a
/// `BoardThumbnailView` of its key position and a clean progress state.
struct CoursePathView:View {
    @ObservedObject var model:CoursePlaceModel

    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:Metrics.sectionGap) {
                headerRow

                if !model.engineHelpAllowed {
                    Label(FairnessPolicy.destinationUnavailable,symbol:.limited)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("course-closed-reason")
                }

                ForEach(model.chapters) {chapter in
                    chapterSection(chapter)
                }
            }
            .frame(maxWidth:.infinity,alignment:.leading)
            .padding(Metrics.sectionGap)
        }
        .accessibilityElement(children:.contain)
        .accessibilityIdentifier("course-path-view")
    }

    private var headerRow:some View {
        HStack(alignment:.center,spacing:Metrics.padding) {
            VStack(alignment:.leading,spacing:Metrics.tightGap) {
                Text("Course")
                    .sectionHeading(.largeTitle.bold())
                Text(verbatim:model.progress.text)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .accessibilityLabel(String(localized:"\(model.progress.explored) of \(model.progress.total) lessons explored",bundle:.checkmate))
                    .accessibilityIdentifier("course-progress-summary")
            }
            Spacer()
            Button("Discovery Board") {
                model.onOpenDiscovery?()
            }
            .buttonStyle(.bordered)
            .disabled(!model.engineHelpAllowed)
            .accessibilityIdentifier("course-discovery-button")
            if let continueAt=model.continueIndex {
                Button("Continue Learning") {
                    model.openLesson(continueAt)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!model.engineHelpAllowed)
                .accessibilityIdentifier("course-continue-button")
            }
        }
    }

    private func chapterSection(_ chapter:CoursePlaceModel.Chapter)->some View {
        VStack(alignment:.leading,spacing:Metrics.smallGap) {
            Text(verbatim:chapter.title)
                .sectionHeading(.title3.bold())
                .accessibilityIdentifier("course-chapter-"+chapter.id)

            VStack(alignment:.leading,spacing:Metrics.smallGap) {
                ForEach(chapter.lessons) {lesson in
                    lessonCard(lesson)
                }
            }
        }
    }

    private func lessonCard(_ lesson:CoursePlaceModel.LessonItem)->some View {
        let disabled = !model.engineHelpAllowed
        return Button {
            model.openLesson(lesson.index)
        } label: {
            HStack(spacing:Metrics.padding) {
                BoardThumbnailView(board:lesson.keyBoard,size:72)
                    .opacity(disabled ? 0.6:1.0)

                VStack(alignment:.leading,spacing:Metrics.tightGap) {
                    HStack(spacing:Metrics.smallGap) {
                        Text(verbatim:lesson.title)
                            .font(.headline)
                            .lineLimit(2)
                        if lesson.isContinueHere {
                            AppSymbol.continueHere.image
                                .foregroundStyle(disabled ? AnyShapeStyle(ClosedRowStyle.color):AnyShapeStyle(Color.accentColor))
                                .help(String(localized:"Continue here",bundle:.checkmate))
                        }
                    }

                    HStack(spacing:Metrics.smallGap) {
                        statusBadge(for:lesson)
                        if lesson.isPractice {
                            Text("Practice Activity")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if lesson.puzzleCount > 0 {
                            Text(String(localized:"\(lesson.puzzleCount) puzzles",bundle:.checkmate))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Spacer(minLength:0)
                AppSymbol.next.image
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .padding(Metrics.smallGap)
            .padding(.leading,lesson.isPractice ? Metrics.practiceIndent:0)
            .frame(maxWidth:.infinity,alignment:.leading)
            .background(.quaternary.opacity(0.35),in:RoundedRectangle(cornerRadius:Metrics.cornerRadius))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.6:1.0)
        .accessibilityIdentifier("course-lesson-"+lesson.id)
    }

    @ViewBuilder
    private func statusBadge(for lesson:CoursePlaceModel.LessonItem)->some View {
        switch lesson.status {
        case .notStarted:
            Text("Not started")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .explored,.practised,.mastered:
            HStack(spacing:4) {
                (lesson.status == .mastered ? AppSymbol.starFilled:AppSymbol.done).image
                    .font(.caption)
                    .foregroundStyle(lesson.status == .mastered ? Color.accentColor:Color(nsColor:NativeColors.success))
                    .accessibilityHidden(true)
                Text(verbatim:lesson.status.title ?? "")
                    .font(.caption.weight(.medium))
            }
        }
    }
}
