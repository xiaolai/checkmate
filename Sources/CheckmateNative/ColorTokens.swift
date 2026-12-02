import AppKit
import CheckmateCore

// App chrome follows macOS appearance, accent and accessibility preferences.
enum NativeColors {
    static var windowBackground:NSColor { .windowBackgroundColor }
    static var secondaryText:NSColor { .secondaryLabelColor }
    static var error:NSColor { .systemRed }
    static var success:NSColor { .systemGreen }
}

// The board is a themed surface, so its marks need contrast against both squares,
// independent of the system accent or the surrounding light/dark window.
struct BoardPalette {
    let lightSquare:NSColor,darkSquare:NSColor,ink:NSColor,protection:NSColor,danger:NSColor
    static let lightPiece=NSColor.white,darkPiece=NSColor.black,pieceOutline=NSColor.black
    /// Check's glow, its ring and the last move's tint are the same in every theme; BoardPlayTests checks their
    /// contrast against each theme's squares (B-15).
    static let check=rgb(1.0,0.15,0.10),checkRing=rgb(0.30,0.02,0.02),lastMove=rgb(1.0,0.84,0.18)
    /// The learner's own marks (B-11), the same in every theme: a bright brush inside a near-black casing, so each reads
    /// on both squares; BoardSketchTests checks both contrasts.
    static let sketchCasing=rgb(0.08,0.08,0.08),sketchGreen=rgb(0.20,0.78,0.30),sketchRed=rgb(0.96,0.26,0.20),sketchBlue=rgb(0.30,0.56,1.0),sketchYellow=rgb(1.0,0.84,0.15)
    private static func rgb(_ r:CGFloat,_ g:CGFloat,_ b:CGFloat)->NSColor {NSColor(srgbRed:r,green:g,blue:b,alpha:1)}
    /// The palette for a stored theme key. Studio and High Contrast each have a hand-tuned light and dark palette (D-36):
    /// the dark one is darker and lower in glare, never a scaled copy of the light one. A legacy key ("wood", "green",
    /// "blue", "neutral") or an unknown one draws as Studio (`AppSettings.canonicalTheme`), so every save still draws.
    ///
    /// The marks drawn the same in every theme set a floor on how dark a square may go: the check ring (B-15) and the
    /// sketch casing (B-11) are near-black and need 3:1 against both squares, so Studio Dark's dark square sits at the
    /// darkest slate that keeps that contrast, with the ring also clearing 3:1 against the check glow.
    static func theme(_ name:String,dark:Bool=false)->BoardPalette {
        switch (AppSettings.canonicalTheme(name),dark) {
        case ("eink",false):return einkLight
        case ("eink",true):return einkDark
        case (_,false):return studioLight
        case (_,true):return studioDark
        }
    }
    /// Studio Light: warm archival paper and warm graphite, with warm near-black, deep teal and oxblood marks.
    static let studioLight=BoardPalette(lightSquare:rgb(0.937,0.914,0.859),darkSquare:rgb(0.588,0.553,0.510),ink:rgb(0.17,0.15,0.13),protection:rgb(0.06,0.22,0.17),danger:rgb(0.36,0.09,0.08))
    /// Studio Dark: cool charcoal slate and deep graphite, so the board recedes in a dark window; marks stay near-black.
    static let studioDark=BoardPalette(lightSquare:rgb(0.600,0.618,0.651),darkSquare:rgb(0.447,0.459,0.490),ink:rgb(0.09,0.10,0.12),protection:rgb(0.03,0.17,0.13),danger:rgb(0.30,0.05,0.05))
    /// High Contrast: neutral paper white and mid grey with the darkest marks, for e-ink-like clarity.
    static let einkLight=BoardPalette(lightSquare:rgb(0.97,0.97,0.97),darkSquare:rgb(0.62,0.62,0.62),ink:rgb(0.05,0.05,0.05),protection:rgb(0.08,0.22,0.14),danger:rgb(0.32,0.08,0.08))
    /// High Contrast in a dark window: the same neutral greys, lowered, keeping its square separation.
    static let einkDark=BoardPalette(lightSquare:rgb(0.80,0.80,0.80),darkSquare:rgb(0.50,0.50,0.50),ink:rgb(0.04,0.04,0.04),protection:rgb(0.05,0.17,0.10),danger:rgb(0.27,0.05,0.05))
}
