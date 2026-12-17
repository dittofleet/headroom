#if os(Windows)
import Foundation
import WinSDK

/// Minimal, zero-dependency Swift bindings to Windows' built-in `gdiplus.dll`
/// flat C API for anti-aliased rounded bars, ClearType text, tray `HICON`s,
/// double-buffered flyout bitmaps, and PNG rendering (`--render`).
final class GDIPlus {
    static let shared = GDIPlus()

    struct RectF {
        var x: Float
        var y: Float
        var width: Float
        var height: Float
    }

    struct SizeF {
        var width: Float
        var height: Float
    }

    struct StartupInput {
        var gdiplusVersion: UInt32 = 1
        var debugEventCallback: UnsafeMutableRawPointer? = nil
        var suppressBackgroundThread: Int32 = 0
        var suppressExternalCodecs: Int32 = 0
    }

    // PixelFormat32bppPARGB = 0x000E200B, PixelFormat32bppARGB = 0x0026200A
    static let pixelFormat32bppARGB: Int32 = 0x0026200A
    static let smoothingModeAntiAlias: Int32 = 4
    static let textRenderingHintAntiAliasGridFit: Int32 = 3
    static let textRenderingHintClearTypeGridFit: Int32 = 5
    static let unitPixel: Int32 = 2
    static let fontStyleRegular: Int32 = 0
    static let fontStyleBold: Int32 = 1
    static let stringAlignmentNear: Int32 = 0
    static let stringAlignmentCenter: Int32 = 1
    static let stringAlignmentFar: Int32 = 2
    static let stringTrimmingEllipsisCharacter: Int32 = 3
    static let stringFormatFlagsNoWrap: Int32 = 0x00001000
    static let stringFormatFlagsMeasureTrailingSpaces: Int32 = 0x00000800

    // Function pointer types
    typealias FnStartup = @convention(c) (UnsafeMutablePointer<UInt>?, UnsafeRawPointer?, UnsafeMutableRawPointer?) -> Int32
    typealias FnCreateBitmapFromScan0 = @convention(c) (Int32, Int32, Int32, Int32, UnsafeMutableRawPointer?, UnsafeMutablePointer<OpaquePointer?>?) -> Int32
    typealias FnDisposeImage = @convention(c) (OpaquePointer?) -> Int32
    typealias FnGetImageGraphicsContext = @convention(c) (OpaquePointer?, UnsafeMutablePointer<OpaquePointer?>?) -> Int32
    typealias FnDeleteGraphics = @convention(c) (OpaquePointer?) -> Int32
    typealias FnSetSmoothingMode = @convention(c) (OpaquePointer?, Int32) -> Int32
    typealias FnSetTextRenderingHint = @convention(c) (OpaquePointer?, Int32) -> Int32
    typealias FnGraphicsClear = @convention(c) (OpaquePointer?, UInt32) -> Int32
    typealias FnCreateSolidFill = @convention(c) (UInt32, UnsafeMutablePointer<OpaquePointer?>?) -> Int32
    typealias FnDeleteBrush = @convention(c) (OpaquePointer?) -> Int32
    typealias FnCreatePen1 = @convention(c) (UInt32, Float, Int32, UnsafeMutablePointer<OpaquePointer?>?) -> Int32
    typealias FnDeletePen = @convention(c) (OpaquePointer?) -> Int32
    typealias FnFillRectangle = @convention(c) (OpaquePointer?, OpaquePointer?, Float, Float, Float, Float) -> Int32
    typealias FnFillEllipse = @convention(c) (OpaquePointer?, OpaquePointer?, Float, Float, Float, Float) -> Int32
    typealias FnDrawLine = @convention(c) (OpaquePointer?, OpaquePointer?, Float, Float, Float, Float) -> Int32
    typealias FnCreatePath = @convention(c) (Int32, UnsafeMutablePointer<OpaquePointer?>?) -> Int32
    typealias FnDeletePath = @convention(c) (OpaquePointer?) -> Int32
    typealias FnStartPathFigure = @convention(c) (OpaquePointer?) -> Int32
    typealias FnAddPathLine = @convention(c) (OpaquePointer?, Float, Float, Float, Float) -> Int32
    typealias FnAddPathBezier = @convention(c) (OpaquePointer?, Float, Float, Float, Float, Float, Float, Float, Float) -> Int32
    typealias FnAddPathArc = @convention(c) (OpaquePointer?, Float, Float, Float, Float, Float, Float) -> Int32
    typealias FnClosePathFigure = @convention(c) (OpaquePointer?) -> Int32
    typealias FnFillPath = @convention(c) (OpaquePointer?, OpaquePointer?, OpaquePointer?) -> Int32
    typealias FnDrawPath = @convention(c) (OpaquePointer?, OpaquePointer?, OpaquePointer?) -> Int32
    typealias FnSetClipRect = @convention(c) (OpaquePointer?, Float, Float, Float, Float, Int32) -> Int32
    typealias FnResetClip = @convention(c) (OpaquePointer?) -> Int32
    typealias FnCreateFontFamilyFromName = @convention(c) (UnsafePointer<UInt16>?, OpaquePointer?, UnsafeMutablePointer<OpaquePointer?>?) -> Int32
    typealias FnDeleteFontFamily = @convention(c) (OpaquePointer?) -> Int32
    typealias FnCreateFont = @convention(c) (OpaquePointer?, Float, Int32, Int32, UnsafeMutablePointer<OpaquePointer?>?) -> Int32
    typealias FnDeleteFont = @convention(c) (OpaquePointer?) -> Int32
    typealias FnCreateStringFormat = @convention(c) (Int32, UInt16, UnsafeMutablePointer<OpaquePointer?>?) -> Int32
    typealias FnDeleteStringFormat = @convention(c) (OpaquePointer?) -> Int32
    typealias FnSetStringFormatAlign = @convention(c) (OpaquePointer?, Int32) -> Int32
    typealias FnSetStringFormatLineAlign = @convention(c) (OpaquePointer?, Int32) -> Int32
    typealias FnSetStringFormatTrimming = @convention(c) (OpaquePointer?, Int32) -> Int32
    typealias FnMeasureString = @convention(c) (OpaquePointer?, UnsafePointer<UInt16>?, Int32, OpaquePointer?, UnsafeRawPointer?, OpaquePointer?, UnsafeMutableRawPointer?, UnsafeMutablePointer<Int32>?, UnsafeMutablePointer<Int32>?) -> Int32
    typealias FnDrawString = @convention(c) (OpaquePointer?, UnsafePointer<UInt16>?, Int32, OpaquePointer?, UnsafeRawPointer?, OpaquePointer?, OpaquePointer?) -> Int32
    typealias FnCreateHICONFromBitmap = @convention(c) (OpaquePointer?, UnsafeMutablePointer<HICON?>?) -> Int32
    typealias FnCreateHBITMAPFromBitmap = @convention(c) (OpaquePointer?, UnsafeMutablePointer<HBITMAP?>?, UInt32) -> Int32
    typealias FnSaveImageToFile = @convention(c) (OpaquePointer?, UnsafePointer<UInt16>?, UnsafePointer<GUID>?, UnsafeRawPointer?) -> Int32
    typealias FnDrawImageRectI = @convention(c) (OpaquePointer?, OpaquePointer?, Int32, Int32, Int32, Int32) -> Int32

    let startup: FnStartup
    let createBitmapFromScan0: FnCreateBitmapFromScan0
    let disposeImage: FnDisposeImage
    let getImageGraphicsContext: FnGetImageGraphicsContext
    let deleteGraphics: FnDeleteGraphics
    let setSmoothingMode: FnSetSmoothingMode
    let setTextRenderingHint: FnSetTextRenderingHint
    let graphicsClear: FnGraphicsClear
    let createSolidFill: FnCreateSolidFill
    let deleteBrush: FnDeleteBrush
    let createPen1: FnCreatePen1
    let deletePen: FnDeletePen
    let fillRectangle: FnFillRectangle
    let fillEllipse: FnFillEllipse
    let drawLine: FnDrawLine
    let createPath: FnCreatePath
    let deletePath: FnDeletePath
    let startPathFigure: FnStartPathFigure
    let addPathLine: FnAddPathLine
    let addPathBezier: FnAddPathBezier
    let addPathArc: FnAddPathArc
    let closePathFigure: FnClosePathFigure
    let fillPath: FnFillPath
    let drawPath: FnDrawPath
    let setClipRect: FnSetClipRect
    let resetClip: FnResetClip
    let createFontFamilyFromName: FnCreateFontFamilyFromName
    let deleteFontFamily: FnDeleteFontFamily
    let createFont: FnCreateFont
    let deleteFont: FnDeleteFont
    let createStringFormat: FnCreateStringFormat
    let deleteStringFormat: FnDeleteStringFormat
    let setStringFormatAlign: FnSetStringFormatAlign
    let setStringFormatLineAlign: FnSetStringFormatLineAlign
    let setStringFormatTrimming: FnSetStringFormatTrimming
    let measureString: FnMeasureString
    let drawString: FnDrawString
    let createHICONFromBitmap: FnCreateHICONFromBitmap
    let createHBITMAPFromBitmap: FnCreateHBITMAPFromBitmap
    let saveImageToFile: FnSaveImageToFile
    let drawImageRectI: FnDrawImageRectI

    /// Built-in GDI+ PNG encoder CLSID: `{557CF406-1A04-11D3-9A73-0000F81EF32E}`.
    static let pngEncoderCLSID = GUID(
        Data1: 0x557CF406,
        Data2: 0x1A04,
        Data3: 0x11D3,
        Data4: (0x9A, 0x73, 0x00, 0x00, 0xF8, 0x1E, 0xF3, 0x2E)
    )

    private init() {
        let hmod = "gdiplus.dll".withCString(encodedAs: UTF16.self) { LoadLibraryW($0) }
        guard let hmod else { fatalError("Failed to load gdiplus.dll") }

        func sym<T>(_ name: String) -> T {
            guard let proc = GetProcAddress(hmod, name) else {
                fatalError("Missing gdiplus symbol: \(name)")
            }
            return unsafeBitCast(proc, to: T.self)
        }

        startup = sym("GdiplusStartup")
        createBitmapFromScan0 = sym("GdipCreateBitmapFromScan0")
        disposeImage = sym("GdipDisposeImage")
        getImageGraphicsContext = sym("GdipGetImageGraphicsContext")
        deleteGraphics = sym("GdipDeleteGraphics")
        setSmoothingMode = sym("GdipSetSmoothingMode")
        setTextRenderingHint = sym("GdipSetTextRenderingHint")
        graphicsClear = sym("GdipGraphicsClear")
        createSolidFill = sym("GdipCreateSolidFill")
        deleteBrush = sym("GdipDeleteBrush")
        createPen1 = sym("GdipCreatePen1")
        deletePen = sym("GdipDeletePen")
        fillRectangle = sym("GdipFillRectangle")
        fillEllipse = sym("GdipFillEllipse")
        drawLine = sym("GdipDrawLine")
        createPath = sym("GdipCreatePath")
        deletePath = sym("GdipDeletePath")
        startPathFigure = sym("GdipStartPathFigure")
        addPathLine = sym("GdipAddPathLine")
        addPathBezier = sym("GdipAddPathBezier")
        addPathArc = sym("GdipAddPathArc")
        closePathFigure = sym("GdipClosePathFigure")
        fillPath = sym("GdipFillPath")
        drawPath = sym("GdipDrawPath")
        setClipRect = sym("GdipSetClipRect")
        resetClip = sym("GdipResetClip")
        createFontFamilyFromName = sym("GdipCreateFontFamilyFromName")
        deleteFontFamily = sym("GdipDeleteFontFamily")
        createFont = sym("GdipCreateFont")
        deleteFont = sym("GdipDeleteFont")
        createStringFormat = sym("GdipCreateStringFormat")
        deleteStringFormat = sym("GdipDeleteStringFormat")
        setStringFormatAlign = sym("GdipSetStringFormatAlign")
        setStringFormatLineAlign = sym("GdipSetStringFormatLineAlign")
        setStringFormatTrimming = sym("GdipSetStringFormatTrimming")
        measureString = sym("GdipMeasureString")
        drawString = sym("GdipDrawString")
        createHICONFromBitmap = sym("GdipCreateHICONFromBitmap")
        createHBITMAPFromBitmap = sym("GdipCreateHBITMAPFromBitmap")
        saveImageToFile = sym("GdipSaveImageToFile")
        drawImageRectI = sym("GdipDrawImageRectI")

        var input = StartupInput()
        var tok: UInt = 0
        _ = startup(&tok, &input, nil)
    }
}

/// A rectangle in layout units.
struct RectF {
    var x: Float
    var y: Float
    var w: Float
    var h: Float

    func contains(x px: Float, y py: Float) -> Bool {
        px >= x && px <= x + w && py >= y && py <= y + h
    }
}

/// ARGB color helper for GDI+.
struct ColorARGB: Equatable {
    var argb: UInt32

    init(_ hex: UInt32, alpha: UInt8 = 0xFF) {
        self.argb = (UInt32(alpha) << 24) | (hex & 0x00FFFFFF)
    }

    init(a: UInt8, r: UInt8, g: UInt8, b: UInt8) {
        self.argb = (UInt32(a) << 24) | (UInt32(r) << 16) | (UInt32(g) << 8) | UInt32(b)
    }

    var a: UInt8 { UInt8((argb >> 24) & 0xFF) }
    var r: UInt8 { UInt8((argb >> 16) & 0xFF) }
    var g: UInt8 { UInt8((argb >> 8) & 0xFF) }
    var b: UInt8 { UInt8(argb & 0xFF) }

    func withAlpha(_ fraction: Float) -> ColorARGB {
        let clamped = max(0, min(1, fraction))
        return ColorARGB(a: UInt8(round(clamped * 255)), r: r, g: g, b: b)
    }

    func blended(fraction: Float, with other: ColorARGB) -> ColorARGB {
        let t = max(0, min(1, fraction))
        let nr = UInt8(round(Float(r) * (1 - t) + Float(other.r) * t))
        let ng = UInt8(round(Float(g) * (1 - t) + Float(other.g) * t))
        let nb = UInt8(round(Float(b) * (1 - t) + Float(other.b) * t))
        return ColorARGB(a: a, r: nr, g: ng, b: nb)
    }
}

/// Ergonomic GDI+ drawing canvas backed by a 32bpp ARGB bitmap.
final class Canvas {
    let width: Int32
    let height: Int32
    let bitmap: OpaquePointer
    let graphics: OpaquePointer
    private let gdip = GDIPlus.shared

    init(width: Int32, height: Int32, clearText: Bool = true) {
        self.width = max(1, width)
        self.height = max(1, height)
        var bmp: OpaquePointer?
        _ = gdip.createBitmapFromScan0(self.width, self.height, 0, GDIPlus.pixelFormat32bppARGB, nil, &bmp)
        guard let bmp else { fatalError("GdipCreateBitmapFromScan0 failed") }
        self.bitmap = bmp
        var gfx: OpaquePointer?
        _ = gdip.getImageGraphicsContext(bmp, &gfx)
        guard let gfx else { fatalError("GdipGetImageGraphicsContext failed") }
        self.graphics = gfx
        _ = gdip.setSmoothingMode(gfx, GDIPlus.smoothingModeAntiAlias)
        _ = gdip.setTextRenderingHint(gfx, clearText ? GDIPlus.textRenderingHintClearTypeGridFit : GDIPlus.textRenderingHintAntiAliasGridFit)
    }

    deinit {
        _ = gdip.deleteGraphics(graphics)
        _ = gdip.disposeImage(bitmap)
    }

    func clear(_ color: ColorARGB) {
        _ = gdip.graphicsClear(graphics, color.argb)
    }

    func fillRect(x: Float, y: Float, w: Float, h: Float, color: ColorARGB) {
        var brush: OpaquePointer?
        _ = gdip.createSolidFill(color.argb, &brush)
        guard let brush else { return }
        defer { _ = gdip.deleteBrush(brush) }
        _ = gdip.fillRectangle(graphics, brush, x, y, w, h)
    }

    func fillEllipse(x: Float, y: Float, w: Float, h: Float, color: ColorARGB) {
        var brush: OpaquePointer?
        _ = gdip.createSolidFill(color.argb, &brush)
        guard let brush else { return }
        defer { _ = gdip.deleteBrush(brush) }
        _ = gdip.fillEllipse(graphics, brush, x, y, w, h)
    }

    func fillRoundedRect(x: Float, y: Float, w: Float, h: Float, radius: Float, color: ColorARGB) {
        guard w > 0, h > 0 else { return }
        let r = min(radius, min(w, h) / 2)
        if r <= 0.5 {
            fillRect(x: x, y: y, w: w, h: h, color: color)
            return
        }
        guard let path = roundedRectPath(x: x, y: y, w: w, h: h, radius: r) else { return }
        defer { _ = gdip.deletePath(path) }
        var brush: OpaquePointer?
        _ = gdip.createSolidFill(color.argb, &brush)
        guard let brush else { return }
        defer { _ = gdip.deleteBrush(brush) }
        _ = gdip.fillPath(graphics, brush, path)
    }

    func strokeRoundedRect(x: Float, y: Float, w: Float, h: Float, radius: Float, width: Float, color: ColorARGB) {
        guard w > 0, h > 0 else { return }
        let r = min(radius, min(w, h) / 2)
        guard let path = roundedRectPath(x: x, y: y, w: w, h: h, radius: r) else { return }
        defer { _ = gdip.deletePath(path) }
        var pen: OpaquePointer?
        _ = gdip.createPen1(color.argb, width, GDIPlus.unitPixel, &pen)
        guard let pen else { return }
        defer { _ = gdip.deletePen(pen) }
        _ = gdip.drawPath(graphics, pen, path)
    }

    func drawLine(x1: Float, y1: Float, x2: Float, y2: Float, width: Float, color: ColorARGB) {
        var pen: OpaquePointer?
        _ = gdip.createPen1(color.argb, width, GDIPlus.unitPixel, &pen)
        guard let pen else { return }
        defer { _ = gdip.deletePen(pen) }
        _ = gdip.drawLine(graphics, pen, x1, y1, x2, y2)
    }

    func drawImage(_ other: Canvas, x: Int32, y: Int32, w: Int32, h: Int32) {
        _ = gdip.drawImageRectI(graphics, other.bitmap, x, y, w, h)
    }

    func setClip(x: Float, y: Float, w: Float, h: Float) {
        _ = gdip.setClipRect(graphics, x, y, w, h, 0) // CombineModeReplace
    }

    func resetClip() {
        _ = gdip.resetClip(graphics)
    }

    func fillPath(_ path: OpaquePointer, color: ColorARGB) {
        var brush: OpaquePointer?
        _ = gdip.createSolidFill(color.argb, &brush)
        guard let brush else { return }
        defer { _ = gdip.deleteBrush(brush) }
        _ = gdip.fillPath(graphics, brush, path)
    }

    private func roundedRectPath(x: Float, y: Float, w: Float, h: Float, radius: Float) -> OpaquePointer? {
        var path: OpaquePointer?
        _ = gdip.createPath(0, &path)
        guard let path else { return nil }
        let d = radius * 2
        _ = gdip.addPathArc(path, x, y, d, d, 180, 90)
        _ = gdip.addPathArc(path, x + w - d, y, d, d, 270, 90)
        _ = gdip.addPathArc(path, x + w - d, y + h - d, d, d, 0, 90)
        _ = gdip.addPathArc(path, x, y + h - d, d, d, 90, 90)
        _ = gdip.closePathFigure(path)
        return path
    }

    func measureText(_ text: String, size: Float, bold: Bool = false, maxWidth: Float = 10000, wrap: Bool = false) -> GDIPlus.SizeF {
        guard let font = makeFont(size: size, bold: bold) else { return .init(width: 0, height: size) }
        defer { _ = gdip.deleteFont(font) }
        let flags: Int32 = (wrap ? 0 : GDIPlus.stringFormatFlagsNoWrap) | GDIPlus.stringFormatFlagsMeasureTrailingSpaces
        var fmt: OpaquePointer?
        _ = gdip.createStringFormat(flags, 0, &fmt)
        defer { if let fmt { _ = gdip.deleteStringFormat(fmt) } }

        var layout = GDIPlus.RectF(x: 0, y: 0, width: maxWidth, height: 10000)
        var bounds = GDIPlus.RectF(x: 0, y: 0, width: 0, height: 0)
        let utf16 = Array(text.utf16)
        utf16.withUnsafeBufferPointer { buf in
            _ = gdip.measureString(graphics, buf.baseAddress, Int32(utf16.count), font, &layout, fmt, &bounds, nil, nil)
        }
        return .init(width: bounds.width, height: bounds.height)
    }

    func drawText(
        _ text: String,
        x: Float,
        y: Float,
        w: Float,
        h: Float,
        size: Float,
        bold: Bool = false,
        color: ColorARGB,
        align: Int32 = GDIPlus.stringAlignmentNear,
        lineAlign: Int32 = GDIPlus.stringAlignmentNear,
        wrap: Bool = false,
        ellipsis: Bool = true
    ) {
        guard let font = makeFont(size: size, bold: bold) else { return }
        defer { _ = gdip.deleteFont(font) }

        var brush: OpaquePointer?
        _ = gdip.createSolidFill(color.argb, &brush)
        guard let brush else { return }
        defer { _ = gdip.deleteBrush(brush) }

        let flags: Int32 = wrap ? 0 : GDIPlus.stringFormatFlagsNoWrap
        var fmt: OpaquePointer?
        _ = gdip.createStringFormat(flags, 0, &fmt)
        defer { if let fmt { _ = gdip.deleteStringFormat(fmt) } }
        if let fmt {
            _ = gdip.setStringFormatAlign(fmt, align)
            _ = gdip.setStringFormatLineAlign(fmt, lineAlign)
            if ellipsis && !wrap {
                _ = gdip.setStringFormatTrimming(fmt, GDIPlus.stringTrimmingEllipsisCharacter)
            }
        }

        var rect = GDIPlus.RectF(x: x, y: y, width: max(1, w), height: max(1, h))
        let utf16 = Array(text.utf16)
        utf16.withUnsafeBufferPointer { buf in
            _ = gdip.drawString(graphics, buf.baseAddress, Int32(utf16.count), font, &rect, fmt, brush)
        }
    }

    private func makeFont(size: Float, bold: Bool) -> OpaquePointer? {
        var fam: OpaquePointer?
        "Segoe UI".withCString(encodedAs: UTF16.self) { wide in
            _ = gdip.createFontFamilyFromName(wide, nil, &fam)
        }
        guard let fam else { return nil }
        defer { _ = gdip.deleteFontFamily(fam) }
        var font: OpaquePointer?
        _ = gdip.createFont(fam, size, bold ? GDIPlus.fontStyleBold : GDIPlus.fontStyleRegular, GDIPlus.unitPixel, &font)
        return font
    }

    func makeHICON() -> HICON? {
        var icon: HICON?
        let status = gdip.createHICONFromBitmap(bitmap, &icon)
        return status == 0 ? icon : nil
    }

    func makeHBITMAP(background: ColorARGB = ColorARGB(0x000000, alpha: 0)) -> HBITMAP? {
        var hbmp: HBITMAP?
        let status = gdip.createHBITMAPFromBitmap(bitmap, &hbmp, background.argb)
        return status == 0 ? hbmp : nil
    }

    func savePNG(to path: String) -> Bool {
        var clsid = GDIPlus.pngEncoderCLSID
        return path.withCString(encodedAs: UTF16.self) { wide in
            gdip.saveImageToFile(bitmap, wide, &clsid, nil) == 0
        }
    }
}
#endif
