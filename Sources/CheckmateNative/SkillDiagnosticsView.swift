import SwiftUI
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

    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:18) {
                headerRow
                metricGrid
                woodpeckerSection
                motifSection
                eloSection
            }
            .padding(18)
        }
    }

    private var headerRow:some View {
        HStack {
            VStack(alignment:.leading,spacing:3) {
                Text("Real Skill Diagnostics")
                    .font(.title2.bold())
                    .accessibilityIdentifier("skill-diagnostics-view")
                Text(profile.currentStage.title)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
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
        return HStack(spacing:12) {
            metricCard(title:String(localized:"Blunders / 10 Moves",bundle:.checkmate),value:latestBlunderText,symbol:"exclamationmark.triangle.fill",color:.red)
            metricCard(title:String(localized:"Woodpecker Speedup",bundle:.checkmate),value:bestSpeedupText,symbol:"bolt.fill",color:.orange)
            metricCard(title:String(localized:"Open Error Cards",bundle:.checkmate),value:"\(summary.errorCabinetOpenCount)",symbol:"tray.full.fill",color:.purple)
            metricCard(title:String(localized:"Estimated Elo",bundle:.checkmate),value:"\(diagnostics.eloTrajectory.last?.estimatedElo ?? profile.estimatedElo)",symbol:"chart.line.uptrend.xyaxis",color:.green)
        }
    }

    private func metricCard(title:String,value:String,symbol:String,color:Color)->some View {
        VStack(alignment:.leading,spacing:6) {
            HStack(spacing:6) {
                Image(systemName:symbol).foregroundStyle(color).accessibilityHidden(true)
                Text(title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Text(value).font(.title2.bold().monospacedDigit())
        }
        .padding(12)
        .frame(maxWidth:.infinity,alignment:.leading)
        .background(RoundedRectangle(cornerRadius:10).fill(Color(nsColor:.controlBackgroundColor)))
    }

    private var woodpeckerSection:some View {
        VStack(alignment:.leading,spacing:8) {
            Text("Woodpecker Cycles").font(.headline)
            if diagnostics.woodpeckerCycles.isEmpty {
                Text("Start a timed 5334 pack cycle to measure median solve time compression across rounds.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(diagnostics.woodpeckerCycles) {cycle in
                    VStack(alignment:.leading,spacing:4) {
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
                        HStack(spacing:12) {
                            ForEach(cycle.rounds) {round in
                                let sec=String(format:"%.1fs",Double(round.medianMs) / 1000.0)
                                let pct=Int((round.firstTryRate * 100).rounded())
                                VStack(alignment:.leading,spacing:2) {
                                    Text(String(localized:"Round \(round.roundNumber)",bundle:.checkmate)).font(.caption2).foregroundStyle(.secondary)
                                    Text("\(sec) · \(pct)%").font(.caption.monospacedDigit())
                                }
                                .padding(6)
                                .background(RoundedRectangle(cornerRadius:6).fill(Color.secondary.opacity(0.10)))
                            }
                        }
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius:10).fill(Color(nsColor:.controlBackgroundColor)))
                }
            }
        }
    }

    private var motifSection:some View {
        VStack(alignment:.leading,spacing:8) {
            Text("Top Error Motifs").font(.headline)
            if diagnostics.topErrorMotifs.isEmpty {
                Text("Play a slow sparring game and run WDL 3-point review to build your personal error cabinet.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(diagnostics.topErrorMotifs,id:\.motif) {item in
                    let total=max(1,item.openCount + item.resolvedCount)
                    let resolvedRatio=Double(item.resolvedCount) / Double(total)
                    HStack(spacing:10) {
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

    private var eloSection:some View {
        VStack(alignment:.leading,spacing:8) {
            Text("Maia Sparring Rating Trajectory").font(.headline)
            if diagnostics.eloTrajectory.isEmpty {
                Text("Complete sparring games against Maia (600–2600) to chart your calibrated rating curve.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                HStack(alignment:.bottom,spacing:8) {
                    ForEach(Array(diagnostics.eloTrajectory.suffix(12).enumerated()),id:\.offset) {_,pt in
                        let normalized=max(0.12,min(1.0,Double(pt.estimatedElo - 200) / 2200.0))
                        VStack(spacing:4) {
                            Text("\(pt.estimatedElo)").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                            RoundedRectangle(cornerRadius:4)
                                .fill(Color.accentColor)
                                .frame(width:24,height:CGFloat(normalized * 72))
                        }
                    }
                }
                .padding(10)
                .frame(maxWidth:.infinity,alignment:.leading)
                .background(RoundedRectangle(cornerRadius:10).fill(Color(nsColor:.controlBackgroundColor)))
            }
        }
    }
}
