import SwiftUI
import Charts
import CheckmateCore

/// Stage 5 Real Skill Diagnostics Dashboard (F-28) — zero vanity streaks or punitive counters!
/// Visualizes the 4 real skill indicators:
/// 1) Blunders per 10 moves trend;
/// 2) Woodpecker round median solve time & speedup compression;
/// 3) Top-5 personal error motifs & resolution progress;
/// 4) Calibrated Maia Elo trajectory (0 -> 2000+);
/// plus 1-click portable cross-platform learner bundle export/import (F-30).
struct SkillDiagnosticsView:View {
    let profile:LearnerProfile
    let diagnostics:LearnerDiagnosticsSnapshot
    let summary:SkillLadderSummary
    let onExportBundle:()->Void
    let onImportBundle:()->Void

    private let metricColumns=[GridItem(.adaptive(minimum:140),spacing:Metrics.cardPadding)]
    private let roundColumns=[GridItem(.adaptive(minimum:110),spacing:Metrics.smallGap)]

    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:Metrics.diagnosticsPadding) {
                headerRow
                metricGrid
                woodpeckerSection
                motifSection
                eloSection
            }
            .padding(Metrics.diagnosticsPadding)
        }
        .softVerticalScrollEdge()
    }

    private var headerRow:some View {
        ViewThatFits(in:.horizontal) {
            HStack {
                headerTitle
                Spacer()
                headerActions
            }
            VStack(alignment:.leading,spacing:Metrics.smallGap) {
                headerTitle
                headerActions
            }
        }
    }

    private var headerTitle:some View {
        VStack(alignment:.leading,spacing:Metrics.hairlineGap) {
            Text("Real Skill Diagnostics")
                .sectionHeading(.title2.bold())
                .accessibilityIdentifier("skill-diagnostics-view")
            Text(profile.currentStage.title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private var headerActions:some View {
        HStack(spacing:Metrics.smallGap) {
            Button("Export Data…",action:onExportBundle)
                .accessibilityIdentifier("diagnostics-export-bundle")
            Button("Import Data…",action:onImportBundle)
                .accessibilityIdentifier("diagnostics-import-bundle")
        }
    }

    private var metricGrid:some View {
        let latestBlunderText:String
        if let last=diagnostics.blunderTrend.last {
            latestBlunderText=String(format:"%.1f",last.blundersPer10Moves)
        } else {
            latestBlunderText="—"
        }
        let bestSpeedupText:String
        if let ratio=diagnostics.woodpeckerCycles.compactMap(\.speedupRatio).max() {
            bestSpeedupText=String(format:"%.2fx",ratio)
        } else {
            bestSpeedupText="—"
        }
        return LazyVGrid(columns:metricColumns,spacing:Metrics.cardPadding) {
            metricCard(title:String(localized:"Blunders / 10 Moves",bundle:.checkmate),value:latestBlunderText,symbol:.warning,color:.red)
            metricCard(title:String(localized:"Woodpecker Speedup",bundle:.checkmate),value:bestSpeedupText,symbol:.speedup,color:.orange)
            metricCard(title:String(localized:"Open Error Cards",bundle:.checkmate),value:"\(summary.errorCabinetOpenCount)",symbol:.trackCabinet,color:.purple)
            metricCard(title:String(localized:"Estimated Elo",bundle:.checkmate),value:"\(diagnostics.eloTrajectory.last?.estimatedElo ?? profile.estimatedElo)",symbol:.eloTrend,color:.green)
        }
    }

    private func metricCard(title:String,value:String,symbol:AppSymbol,color:Color)->some View {
        GroupBox {
            VStack(alignment:.leading,spacing:Metrics.compactGap) {
                HStack(spacing:Metrics.compactGap) {
                    symbol.image.foregroundStyle(color).accessibilityHidden(true)
                    Text(title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Text(value).font(.title2.bold().monospacedDigit())
            }
            .frame(maxWidth:.infinity,alignment:.leading)
            .padding(Metrics.tightGap)
        }
        .accessibilityElement(children:.combine)
    }

    private var woodpeckerSection:some View {
        VStack(alignment:.leading,spacing:Metrics.smallGap) {
            Text("Woodpecker Cycles").sectionHeading()
            if diagnostics.woodpeckerCycles.isEmpty {
                Text("Start a timed 5334 pack cycle to measure median solve time compression across rounds.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(diagnostics.woodpeckerCycles) {cycle in
                    GroupBox {
                        VStack(alignment:.leading,spacing:Metrics.tightGap) {
                            HStack {
                                Text(cycle.title).font(.subheadline.weight(.semibold))
                                Spacer()
                                if let ratio=cycle.speedupRatio {
                                    let formatted=String(format:"%.2fx",ratio)
                                    Text(String(localized:"Speedup \(formatted)",bundle:.checkmate))
                                        .font(.caption.bold().monospacedDigit())
                                        .foregroundStyle(.green)
                                }
                            }
                            LazyVGrid(columns:roundColumns,spacing:Metrics.smallGap) {
                                ForEach(cycle.rounds) {round in
                                    let sec=String(format:"%.1fs",Double(round.medianMs) / 1000.0)
                                    let pct=Int((round.firstTryRate * 100).rounded())
                                    VStack(alignment:.leading,spacing:Metrics.microGap) {
                                        Text(String(localized:"Round \(round.roundNumber)",bundle:.checkmate)).font(.caption2).foregroundStyle(.secondary)
                                        Text("\(sec) · \(pct)%").font(.caption.monospacedDigit())
                                    }
                                    .padding(Metrics.compactGap)
                                    .background(RoundedRectangle(cornerRadius:Metrics.compactRadius).fill(Color.secondary.opacity(0.10)))
                                    .frame(maxWidth:.infinity,alignment:.leading)
                                }
                            }
                        }
                        .frame(maxWidth:.infinity,alignment:.leading)
                    }
                }
            }
        }
    }

    private var motifSection:some View {
        VStack(alignment:.leading,spacing:Metrics.smallGap) {
            Text("Top Error Motifs").sectionHeading()
            if diagnostics.topErrorMotifs.isEmpty {
                Text("Play a slow sparring game and run WDL 3-point review to build your personal error cabinet.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(diagnostics.topErrorMotifs,id:\.motif) {item in
                    let total=max(1,item.openCount + item.resolvedCount)
                    let resolvedRatio=Double(item.resolvedCount) / Double(total)
                    HStack(spacing:Metrics.controlHorizontalPadding) {
                        Text(item.motif.replacingOccurrences(of:"_",with:" ").capitalized)
                            .font(.subheadline)
                            .frame(width:150,alignment:.leading)
                        ProgressView(value:resolvedRatio)
                            .tint(.green)
                        Text("\(item.resolvedCount)/\(total)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private struct EloBarPoint:Identifiable {
        let id:Int
        let label:String
        let elo:Int
    }

    private var eloSection:some View {
        VStack(alignment:.leading,spacing:Metrics.smallGap) {
            Text("Maia Sparring Rating Trajectory").sectionHeading()
            if diagnostics.eloTrajectory.isEmpty {
                Text("Complete sparring games against Maia (600–2600) to chart your calibrated rating curve.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                let points=Array(diagnostics.eloTrajectory.suffix(12).enumerated()).map {index,pt in
                    EloBarPoint(id:index,label:"#\(index + 1)",elo:pt.estimatedElo)
                }
                GroupBox {
                    Chart(points) {point in
                        BarMark(
                            x:.value(String(localized:"Game",bundle:.checkmate),point.label),
                            y:.value(String(localized:"Estimated Elo",bundle:.checkmate),point.elo)
                        )
                        .foregroundStyle(Color.accentColor)
                        .cornerRadius(Metrics.subtleRadius)
                        .annotation(position:.top) {
                            Text("\(point.elo)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .chartYScale(domain:.automatic(includesZero:false))
                    .frame(height:130)
                    .padding(Metrics.tightGap)
                }
            }
        }
    }
}
