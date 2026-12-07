import SwiftUI
import CheckmateCore

/// Keyboard-driven ⌘K spotlight palette indexing all `CommandPaletteModel` destinations.
struct CommandPaletteView:View {
    @ObservedObject var model:CommandPaletteModel
    var onDismiss:()->Void

    @FocusState private var searchFocused:Bool
    @Environment(\.self) private var environment

    var body:some View {
        VStack(spacing:0) {
            searchHeader
            resultsList
        }
        .safeAreaInset(edge:.bottom,spacing:0) {
            footerHint
        }
        .frame(
            minWidth:Metrics.paletteMinWidth,
            idealWidth:Metrics.paletteIdealWidth,
            minHeight:Metrics.paletteMinHeight,
            idealHeight:Metrics.paletteIdealHeight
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
            .keyboardShortcut(.cancelAction)
            .font(.caption)
            .accessibilityIdentifier("command-palette-close")
        }
        .padding(.horizontal,Metrics.padding)
        .padding(.vertical,Metrics.cardPadding)
        .background(.bar)
    }

    @ViewBuilder private var resultsList:some View {
        if model.results.isEmpty {
            ContentUnavailableView {
                Label(String(localized:"No matching destinations.",bundle:.checkmate),symbol:.search)
            }
            .frame(maxWidth:.infinity,maxHeight:.infinity)
            .accessibilityIdentifier("command-palette-empty")
        } else {
            ScrollViewReader {proxy in
                ScrollView {
                    LazyVStack(spacing:Metrics.microGap) {
                        ForEach(model.results) {item in
                            paletteRow(item)
                                .id(item.id)
                        }
                    }
                    .padding(Metrics.smallGap)
                }
                .softVerticalScrollEdge()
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
        let selectedPrimary=AccentContrast.foreground(in:environment)
        let selectedSecondary=AccentContrast.secondaryForeground(in:environment)
        let selectedBadgeFill=AccentContrast.badgeFill(in:environment)
        return Button {
            model.execute(item)
            onDismiss()
        } label: {
            HStack(spacing:Metrics.smallGap) {
                item.symbol.image
                    .font(.body)
                    .foregroundStyle(selected ? selectedPrimary:Color.accentColor)
                    .frame(width:Metrics.promotionIconSize)
                    .accessibilityHidden(true)

                VStack(alignment:.leading,spacing:1) {
                    Text(verbatim:item.title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(selected ? selectedPrimary:Color.primary)
                        .lineLimit(1)
                    if !item.subtitle.isEmpty {
                        Text(verbatim:item.subtitle)
                            .font(.caption)
                            .foregroundStyle(selected ? selectedSecondary:Color.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength:0)

                Text(verbatim:item.category)
                    .font(.caption2)
                    .foregroundStyle(selected ? selectedSecondary:Color.secondary)
                    .padding(.horizontal,Metrics.compactGap)
                    .padding(.vertical,Metrics.microGap)
                    .background(selected ? selectedBadgeFill:Color.secondary.opacity(0.12),in:Capsule())
            }
            .padding(.horizontal,Metrics.controlHorizontalPadding)
            .padding(.vertical,Metrics.paletteRowVerticalPadding)
        }
        .buttonStyle(AdaptiveCardButtonStyle(
            cornerRadius:Metrics.compactRadius,
            fill:selected ? Color.accentColor:Color.clear,
            border:Color.clear,
            borderWidth:0
        ))
        .frame(maxWidth:.infinity,alignment:.leading)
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
        .padding(.vertical,Metrics.smallGap)
        .background(Color(nsColor:.windowBackgroundColor))
    }

    private func executeSelectionAndClose() {
        model.executeSelected()
        onDismiss()
    }
}
