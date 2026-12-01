import SwiftUI
import CheckmateCore

/// Keyboard-driven ⌘K spotlight palette indexing all `CommandPaletteModel` destinations.
struct CommandPaletteView:View {
    @ObservedObject var model:CommandPaletteModel
    var onDismiss:()->Void

    @FocusState private var searchFocused:Bool

    var body:some View {
        VStack(spacing:0) {
            searchHeader
            Divider()
            resultsList
            Divider()
            footerHint
        }
        .frame(width:540,height:380)
        .background(.regularMaterial,in:RoundedRectangle(cornerRadius:12))
        .overlay(
            RoundedRectangle(cornerRadius:12)
                .strokeBorder(.quaternary,lineWidth:1)
        )
        .onAppear {
            searchFocused=true
            if model.selectedID == nil {
                model.selectedID=model.results.first?.id
            }
        }
        .onKeyPress(.upArrow) {
            model.moveSelection(-1)
            return .handled
        }
        .onKeyPress(.downArrow) {
            model.moveSelection(1)
            return .handled
        }
        .onKeyPress(.return) {
            executeSelectionAndClose()
            return .handled
        }
        .onKeyPress(.escape) {
            onDismiss()
            return .handled
        }
        .accessibilityElement(children:.contain)
        .accessibilityIdentifier("command-palette-view")
    }

    private var searchHeader:some View {
        HStack(spacing:Metrics.smallGap) {
            AppSymbol.search.image
                .font(.title3)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            TextField("Jump to a lesson, game, or command…",text:$model.query)
                .textFieldStyle(.plain)
                .font(.title3)
                .focused($searchFocused)
                .onSubmit {
                    executeSelectionAndClose()
                }
                .accessibilityIdentifier("command-palette-search")

            if !model.query.isEmpty {
                Button("Clear") {
                    model.query=""
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .accessibilityIdentifier("command-palette-clear")
            }

            Button("Close") {
                onDismiss()
            }
            .buttonStyle(.borderless)
            .font(.caption)
            .accessibilityIdentifier("command-palette-close")
        }
        .padding(.horizontal,Metrics.padding)
        .padding(.vertical,12)
    }

    @ViewBuilder private var resultsList:some View {
        if model.results.isEmpty {
            VStack(spacing:Metrics.smallGap) {
                AppSymbol.search.image
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text("No matching destinations.")
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth:.infinity,maxHeight:.infinity)
            .accessibilityIdentifier("command-palette-empty")
        } else {
            ScrollViewReader {proxy in
                ScrollView {
                    LazyVStack(spacing:2) {
                        ForEach(model.results) {item in
                            paletteRow(item)
                                .id(item.id)
                        }
                    }
                    .padding(Metrics.smallGap)
                }
                .onChange(of:model.selectedID) {_,newID in
                    if let newID {
                        proxy.scrollTo(newID,anchor:.center)
                    }
                }
            }
            .accessibilityIdentifier("command-palette-results")
        }
    }

    private func paletteRow(_ item:CommandPaletteItem)->some View {
        let selected=model.selectedID == item.id
        return Button {
            model.execute(item)
            onDismiss()
        } label: {
            HStack(spacing:Metrics.smallGap) {
                item.symbol.image
                    .font(.body)
                    .foregroundStyle(selected ? Color.white:Color.accentColor)
                    .frame(width:24)
                    .accessibilityHidden(true)

                VStack(alignment:.leading,spacing:1) {
                    Text(verbatim:item.title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(selected ? Color.white:Color.primary)
                        .lineLimit(1)
                    if !item.subtitle.isEmpty {
                        Text(verbatim:item.subtitle)
                            .font(.caption)
                            .foregroundStyle(selected ? Color.white.opacity(0.85):Color.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength:0)

                Text(verbatim:item.category)
                    .font(.caption2)
                    .foregroundStyle(selected ? Color.white.opacity(0.85):Color.secondary)
                    .padding(.horizontal,6)
                    .padding(.vertical,2)
                    .background(selected ? Color.white.opacity(0.18):Color.secondary.opacity(0.12),in:Capsule())
            }
            .padding(.horizontal,10)
            .padding(.vertical,7)
            .frame(maxWidth:.infinity,alignment:.leading)
            .background(selected ? Color.accentColor:Color.clear,in:RoundedRectangle(cornerRadius:6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected:[])
        .accessibilityIdentifier("command-palette-item-"+item.id)
    }

    private var footerHint:some View {
        HStack(spacing:Metrics.padding) {
            Text("Use Up and Down arrows to choose, Return to open, and Escape to close.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal,Metrics.padding)
        .padding(.vertical,8)
    }

    private func executeSelectionAndClose() {
        model.executeSelected()
        onDismiss()
    }
}
