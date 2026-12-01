import SwiftUI
import UniformTypeIdentifiers
import CheckmateCore

/// Games place: unified list of played games, imported PGNs, and saved reviews,
/// opening directly into Review on click, with drag-and-drop and a single Import action.
struct GamesView:View {
    @ObservedObject var model:GamesPlaceModel
    @State private var dropTargeted=false

    var body:some View {
        VStack(alignment:.leading,spacing:Metrics.padding) {
            headerRow
            searchRow
            listArea
        }
        .padding(Metrics.sectionGap)
        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius:Metrics.cornerRadius)
                    .stroke(Color.accentColor,lineWidth:3)
                    .padding(Metrics.smallGap)
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of:[.fileURL,.plainText],isTargeted:$dropTargeted) {providers in
            model.handleDrop(providers)
        }
        .accessibilityElement(children:.contain)
        .accessibilityIdentifier("games-view")
    }

    private var headerRow:some View {
        HStack(alignment:.center,spacing:Metrics.padding) {
            Text("Games")
                .sectionHeading(.largeTitle.bold())
            Spacer()
            Button("Import PGN or FEN…") {
                model.importPGN()
            }
            .help(String(localized:"Open a PGN or FEN file, or drop one anywhere in this list.",bundle:.checkmate))
            .accessibilityIdentifier("games-import-button")
        }
    }

    private var searchRow:some View {
        HStack(spacing:Metrics.smallGap) {
            AppSymbol.search.image
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Search games, players, or events",text:$model.query)
                .textFieldStyle(.plain)
                .accessibilityIdentifier("games-search-field")
            if !model.query.isEmpty {
                Button("Clear Search") {
                    model.query=""
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .accessibilityIdentifier("games-clear-search")
            }
        }
        .padding(.horizontal,10)
        .padding(.vertical,6)
        .background(.quaternary.opacity(0.4),in:RoundedRectangle(cornerRadius:Metrics.cornerRadius))
    }

    @ViewBuilder private var listArea:some View {
        let entries=model.filteredEntries
        if entries.isEmpty {
            let searching = !model.query.isEmpty
            ContentUnavailableView {
                Label(
                    searching ? String(localized:"No Matching Games",bundle:.checkmate):String(localized:"No Games Yet",bundle:.checkmate),
                    symbol:searching ? .search:.gameActivity
                )
            } description: {
                Text(
                    searching
                        ? String(localized:"Try another player, event, or year.",bundle:.checkmate)
                        : String(localized:"Play a game or drop a PGN or FEN file here to review it.",bundle:.checkmate)
                )
            } actions: {
                if searching {
                    Button("Clear Search") {model.query=""}
                }
            }
            .frame(maxWidth:.infinity,maxHeight:.infinity)
        } else {
            ScrollView {
                LazyVStack(spacing:Metrics.smallGap) {
                    ForEach(entries) {entry in
                        gameRow(entry)
                    }
                }
                .accessibilityIdentifier("games-list")
            }
        }
    }

    private func gameRow(_ entry:GamesPlaceModel.Entry)->some View {
        Button {
            model.open(entry)
        } label: {
            HStack(spacing:Metrics.padding) {
                entry.symbol.image
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .frame(width:24)
                    .accessibilityHidden(true)

                VStack(alignment:.leading,spacing:2) {
                    Text(verbatim:entry.title)
                        .font(.headline)
                        .lineLimit(1)
                    if !entry.subtitle.isEmpty {
                        Text(verbatim:entry.subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength:0)
                Text(verbatim:ReviewFormat.result(entry.result))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(Metrics.smallGap)
            .frame(maxWidth:.infinity,alignment:.leading)
            .background(.quaternary.opacity(0.35),in:RoundedRectangle(cornerRadius:Metrics.cornerRadius))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if case .savedReview(let id)=entry.kind {
                Button("Rename…") {model.renameReview(id)}
                Button("Delete Saved Review…",role:.destructive) {model.deleteReview(id)}
            }
        }
        .accessibilityIdentifier("games-entry-"+entry.id)
    }
}
