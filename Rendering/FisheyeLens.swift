import AppKit
import CoreImage
import QuartzCore

/// NSView subclass that notifies when AppKit updates backing properties (display changes / DPI moves).
class BackingAwareFlippedView: FlippedView {
    var onBackingPropertiesChanged: (() -> Void)?

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        onBackingPropertiesChanged?()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onBackingPropertiesChanged?()
    }
}

/// GPU-accelerated barrel fisheye lens (`CIBumpDistortion`, strength 0.44).
/// - Supports live CoreAnimation `layer.filters` mode (`init(targetView:)`) for Fullscreen Vibe Mode,
///   and pixel-resolution clamped CoreImage surface mode (`init(targetView:sourceView:sourceHolder:)`)
///   for the desktop widget so Retina `2.0x` outputs stay crisp and re-render only on visual changes.
final class FisheyeLens {
    /// Barrel strength matching upstream `FisheyeLens.Strength`.
    static let strength: Double = 0.44

    private static let sharedCIContext: CIContext = CIContext(options: [
        .useSoftwareRenderer: false,
        .highQualityDownsample: true
    ])

    private static let softwareCIContext: CIContext = CIContext(options: [
        .useSoftwareRenderer: true
    ])

    private weak var targetView: NSView?
    private weak var sourceView: NSView?
    private weak var sourceHolder: NSView?
    private weak var customSourceLayer: CALayer?
    private let filteredLayer: CALayer?

    private(set) var isActive: Bool = false
    private(set) var currentScaleFactor: CGFloat = 1.0
    private(set) var lastRenderedImage: CGImage?
    private(set) var renderPassCount: Int = 0

    var onNeedsRerender: (() -> Void)?

    private var boundsObserver: NSObjectProtocol?
    private var screenObserver: NSObjectProtocol?
    private var backingObserver: NSObjectProtocol?
    private weak var observedWindow: NSWindow?

    private var lastRenderedRevision: UInt64 = UInt64.max
    private var lastRenderedPixelSize: CGSize = .zero
    private var lastRenderedScale: CGFloat = 0
    private var lastRenderedCanvasFrame: CGRect = .zero

    private var reusablePixelData: NSMutableData?
    private var reusableCGContext: CGContext?
    private var reusablePxW: Int = 0
    private var reusablePxH: Int = 0
    private let reusableBumpFilter: CIFilter? = CIFilter(name: "CIBumpDistortion")

    var usesPixelSurfaceMode: Bool { sourceView != nil && filteredLayer != nil }

    /// Live layer-filter mode (used by FullscreenVibeWindow).
    init(targetView: NSView) {
        self.targetView = targetView
        self.sourceView = nil
        self.sourceHolder = nil
        self.customSourceLayer = nil
        self.filteredLayer = nil

        configureView(targetView)
        syncScaleAndWindowObservers()
    }

    /// Pixel-resolution clamped surface mode (used by MainOverlayController desktop widget).
    init(targetView: NSView, sourceView: NSView, sourceHolder: NSView, sourceLayer: CALayer? = nil) {
        self.targetView = targetView
        self.sourceView = sourceView
        self.sourceHolder = sourceHolder
        self.customSourceLayer = sourceLayer
        let fl = CALayer()
        fl.isHidden = true
        fl.contentsGravity = .resize
        fl.masksToBounds = true
        self.filteredLayer = fl

        configureView(targetView)
        configureView(sourceHolder)
        configureView(sourceView)
        targetView.layer?.addSublayer(fl)
        if let aware = targetView as? BackingAwareFlippedView {
            aware.onBackingPropertiesChanged = { [weak self] in
                self?.handleBackingOrScreenChange()
            }
        }
        syncScaleAndWindowObservers()
    }

    deinit {
        if let obs = boundsObserver { NotificationCenter.default.removeObserver(obs) }
        if let obs = screenObserver { NotificationCenter.default.removeObserver(obs) }
        if let obs = backingObserver { NotificationCenter.default.removeObserver(obs) }
    }

    private func configureView(_ view: NSView) {
        view.wantsLayer = true
        if !usesPixelSurfaceMode {
            view.layerUsesCoreImageFilters = true
        }
        view.postsFrameChangedNotifications = true
        if view === targetView {
            boundsObserver = NotificationCenter.default.addObserver(
                forName: NSView.frameDidChangeNotification,
                object: view,
                queue: .main
            ) { [weak self] _ in
                self?.handleFrameChanged()
            }
        }
    }

    func effectiveBackingScale() -> CGFloat {
        let winScale = targetView?.window?.backingScaleFactor
            ?? sourceView?.window?.backingScaleFactor
        return max(1.0, winScale ?? NSScreen.main?.backingScaleFactor ?? 2.0)
    }

    func syncScaleAndWindowObservers() {
        let win = targetView?.window ?? sourceView?.window
        if win !== observedWindow {
            if let obs = screenObserver { NotificationCenter.default.removeObserver(obs); screenObserver = nil }
            if let obs = backingObserver { NotificationCenter.default.removeObserver(obs); backingObserver = nil }
            observedWindow = win
            if let win {
                screenObserver = NotificationCenter.default.addObserver(
                    forName: NSWindow.didChangeScreenNotification,
                    object: win,
                    queue: .main
                ) { [weak self] _ in
                    self?.handleBackingOrScreenChange()
                }
                backingObserver = NotificationCenter.default.addObserver(
                    forName: NSWindow.didChangeBackingPropertiesNotification,
                    object: win,
                    queue: .main
                ) { [weak self] _ in
                    self?.handleBackingOrScreenChange()
                }
            }
        }

        let scale = effectiveBackingScale()
        currentScaleFactor = scale
        if let layer = targetView?.layer {
            Self.applyRetinaLayerSettings(layer, scale: scale, recursive: true)
        }
        if let fl = filteredLayer {
            fl.frame = targetView?.bounds ?? .zero
            Self.applyRetinaLayerSettings(fl, scale: scale, recursive: false)
        }
    }

    static func applyRetinaLayerSettings(_ layer: CALayer, scale: CGFloat, recursive: Bool) {
        layer.contentsScale = scale
        layer.rasterizationScale = scale
        layer.magnificationFilter = .trilinear
        layer.minificationFilter = .trilinear
        if recursive, let subs = layer.sublayers {
            for sub in subs {
                applyRetinaLayerSettings(sub, scale: scale, recursive: true)
            }
        }
    }

    private func handleFrameChanged() {
        syncScaleAndWindowObservers()
        if usesPixelSurfaceMode {
            guard let targetView, let sourceView else { return }
            let scale = currentScaleFactor
            let pxW = max(2, Int(round(targetView.bounds.width * scale)))
            let pxH = max(2, Int(round(targetView.bounds.height * scale)))
            let pxSize = CGSize(width: pxW, height: pxH)
            let canvasFrame = sourceView.frame
            if lastRenderedImage != nil,
               pxSize == lastRenderedPixelSize,
               canvasFrame == lastRenderedCanvasFrame,
               abs(scale - lastRenderedScale) < 0.01 {
                return
            }
            markDirty()
            if isActive { onNeedsRerender?() }
        } else {
            updateFilterParameters()
        }
    }

    private func handleBackingOrScreenChange() {
        let old = currentScaleFactor
        syncScaleAndWindowObservers()
        if abs(old - currentScaleFactor) > 0.01 {
            markDirty()
        }
        if isActive {
            if usesPixelSurfaceMode {
                onNeedsRerender?()
            } else {
                updateFilterParameters()
            }
        }
    }

    func markDirty() {
        lastRenderedRevision = UInt64.max
        lastRenderedPixelSize = .zero
    }

    func setActive(_ active: Bool) {
        syncScaleAndWindowObservers()
        if isActive == active {
            if active && !usesPixelSurfaceMode {
                updateFilterParameters()
            }
            return
        }
        isActive = active

        if usesPixelSurfaceMode {
            if active {
                sourceHolder?.alphaValue = 0.0
                filteredLayer?.isHidden = false
                markDirty()
            } else {
                filteredLayer?.isHidden = true
                filteredLayer?.contents = nil
                lastRenderedImage = nil
                sourceHolder?.alphaValue = 1.0
                markDirty()
            }
            return
        }

        guard let view = targetView else { return }
        view.wantsLayer = true
        view.layerUsesCoreImageFilters = true

        if !active {
            view.layer?.filters = []
            return
        }

        guard let bump = CIFilter(name: "CIBumpDistortion") else { return }
        bump.name = "LyricalFisheyeBump"
        view.layer?.filters = [bump]
        updateFilterParameters()
    }

    func updateSize() {
        handleFrameChanged()
    }

    func updateFilterParameters() {
        guard isActive, let view = targetView, let layer = view.layer else { return }
        syncScaleAndWindowObservers()
        if usesPixelSurfaceMode { return }

        let w = Double(view.bounds.width)
        let h = Double(view.bounds.height)
        guard w > 4, h > 4 else { return }

        let cx = w * 0.5
        let cy = h * 0.5
        let radius = max(w, h) * 0.58

        layer.setValue(CIVector(x: cx, y: cy), forKeyPath: "filters.LyricalFisheyeBump.inputCenter")
        layer.setValue(NSNumber(value: radius), forKeyPath: "filters.LyricalFisheyeBump.inputRadius")
        layer.setValue(NSNumber(value: Self.strength), forKeyPath: "filters.LyricalFisheyeBump.inputScale")
    }

    /// Re-renders pixel-resolution `CIBumpDistortion` output only when `revision`, widget pixel size,
    /// backing scale, or inset canvas frame changed.
    @discardableResult
    func renderIfNeeded(contentRevision: UInt64, force: Bool = false) -> Bool {
        guard isActive, usesPixelSurfaceMode,
              let targetView, let sourceView, let fl = filteredLayer else {
            return false
        }

        syncScaleAndWindowObservers()
        let scale = currentScaleFactor
        let w = targetView.bounds.width
        let h = targetView.bounds.height
        guard w >= 4, h >= 4 else { return false }

        let pxW = max(2, Int(round(w * scale)))
        let pxH = max(2, Int(round(h * scale)))
        let pxSize = CGSize(width: pxW, height: pxH)
        let canvasFrame = sourceView.frame

        if !force,
           lastRenderedRevision == contentRevision,
           lastRenderedPixelSize == pxSize,
           abs(lastRenderedScale - scale) < 0.01,
           lastRenderedCanvasFrame == canvasFrame {
            return false
        }

        guard let sourceLayer = customSourceLayer ?? sourceView.layer,
              let outCG = renderDistortedSurface(
                sourceLayer: sourceLayer,
                stagePixelWidth: pxW,
                stagePixelHeight: pxH,
                scale: scale,
                canvasOrigin: canvasFrame.origin
              ) else {
            return false
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fl.frame = targetView.bounds
        fl.contentsScale = scale
        fl.rasterizationScale = scale
        fl.magnificationFilter = .trilinear
        fl.minificationFilter = .trilinear
        fl.contents = outCG
        fl.isHidden = false
        CATransaction.commit()

        lastRenderedImage = outCG
        lastRenderedRevision = contentRevision
        lastRenderedPixelSize = pxSize
        lastRenderedScale = scale
        lastRenderedCanvasFrame = canvasFrame
        renderPassCount += 1
        return true
    }

    private func ensureSurfaceContext(pxW: Int, pxH: Int, colorSpace: CGColorSpace) -> (CGContext, NSMutableData)? {
        let byteCount = pxW * pxH * 4
        if let ctx = reusableCGContext, let data = reusablePixelData, reusablePxW == pxW, reusablePxH == pxH {
            memset(data.mutableBytes, 0, byteCount)
            return (ctx, data)
        }
        guard let data = NSMutableData(length: byteCount),
              let ctx = CGContext(
                data: data.mutableBytes,
                width: pxW,
                height: pxH,
                bitsPerComponent: 8,
                bytesPerRow: pxW * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            reusableCGContext = nil
            reusablePixelData = nil
            reusablePxW = 0
            reusablePxH = 0
            return nil
        }
        reusablePixelData = data
        reusableCGContext = ctx
        reusablePxW = pxW
        reusablePxH = pxH
        return (ctx, data)
    }

    private func renderDistortedSurface(
        sourceLayer: CALayer,
        stagePixelWidth pxW: Int,
        stagePixelHeight pxH: Int,
        scale: CGFloat,
        canvasOrigin: CGPoint
    ) -> CGImage? {
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let (ctx, _) = ensureSurfaceContext(pxW: pxW, pxH: pxH, colorSpace: cs) else { return nil }
        return Self.distortLayer(
            sourceLayer: sourceLayer,
            into: ctx,
            stagePixelWidth: pxW,
            stagePixelHeight: pxH,
            scale: scale,
            canvasOrigin: canvasOrigin,
            colorSpace: cs,
            bumpFilter: reusableBumpFilter
        )
    }

    /// Renders `sourceLayer` into a pixel-resolution `CGContext`, clamps extent edges via `clampedToExtent()`,
    /// runs `CIBumpDistortion` at pixel coordinates, and crops back cleanly so corners never smear or tear.
    static func renderDistortedCGImage(
        sourceLayer: CALayer,
        stagePixelWidth pxW: Int,
        stagePixelHeight pxH: Int,
        scale: CGFloat,
        canvasOrigin: CGPoint = .zero
    ) -> CGImage? {
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: pxW,
            height: pxH,
            bitsPerComponent: 8,
            bytesPerRow: pxW * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.clear(CGRect(x: 0, y: 0, width: pxW, height: pxH))
        return distortLayer(
            sourceLayer: sourceLayer,
            into: ctx,
            stagePixelWidth: pxW,
            stagePixelHeight: pxH,
            scale: scale,
            canvasOrigin: canvasOrigin,
            colorSpace: cs,
            bumpFilter: CIFilter(name: "CIBumpDistortion")
        )
    }

    private static func distortLayer(
        sourceLayer: CALayer,
        into ctx: CGContext,
        stagePixelWidth pxW: Int,
        stagePixelHeight pxH: Int,
        scale: CGFloat,
        canvasOrigin: CGPoint,
        colorSpace cs: CGColorSpace,
        bumpFilter: CIFilter?
    ) -> CGImage? {
        // Ensure flipped view/glyph layers never invert if rendered before AppKit propagates backing flip.
        let tempFlipped = !sourceLayer.isGeometryFlipped && !sourceLayer.contentsAreFlipped()
        if tempFlipped { sourceLayer.isGeometryFlipped = true }
        defer { if tempFlipped { sourceLayer.isGeometryFlipped = false } }

        ctx.saveGState()
        // Flip into FlippedView point coordinates at full backing pixel resolution.
        ctx.translateBy(x: 0, y: CGFloat(pxH))
        ctx.scaleBy(x: scale, y: -scale)
        ctx.translateBy(x: canvasOrigin.x, y: canvasOrigin.y)
        sourceLayer.render(in: ctx)
        ctx.restoreGState()

        guard let rawCG = ctx.makeImage() else { return nil }
        let src = CIImage(cgImage: rawCG)
        let extent = src.extent
        let clamped = src.clampedToExtent()

        guard let bump = bumpFilter ?? CIFilter(name: "CIBumpDistortion") else { return rawCG }
        bump.setValue(clamped, forKey: kCIInputImageKey)
        bump.setValue(CIVector(x: extent.midX, y: extent.midY), forKey: kCIInputCenterKey)
        bump.setValue(NSNumber(value: Double(max(extent.width, extent.height)) * 0.58), forKey: kCIInputRadiusKey)
        bump.setValue(NSNumber(value: Self.strength), forKey: kCIInputScaleKey)

        guard let output = bump.outputImage?.cropped(to: extent) else { return rawCG }
        if let gpuCG = sharedCIContext.createCGImage(output, from: extent, format: .RGBA8, colorSpace: cs) {
            return gpuCG
        }
        return softwareCIContext.createCGImage(output, from: extent, format: .RGBA8, colorSpace: cs)
    }

    /// Analytic inverse of `r -> r * (1 - k + k * r^2)` matching upstream `FisheyeLens.Map(u, v)`.
    static func map(u: Double, v: Double) -> CGPoint {
        let target = sqrt((u * u) + (v * v))
        if target < 1e-9 { return .zero }

        var r = target
        for _ in 0..<8 {
            let f = (r * (1.0 - strength + (strength * r * r))) - target
            let slope = 1.0 - strength + (3.0 * strength * r * r)
            r -= f / slope
        }
        let s = r / target
        return CGPoint(x: u * s, y: v * s)
    }
}
