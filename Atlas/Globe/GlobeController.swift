import SceneKit
import SwiftUI
import UIKit
import simd

/// Owns the SceneKit globe: the textured earth, a sharp map patch for close zoom, a transparent
/// weather overlay shell, drag to turn (with a little inertia), pinch and double-tap to zoom, and
/// fly-to animations. Publishes where each marker sits on screen so SwiftUI can draw crisp labels on top.
@MainActor @Observable
final class GlobeController: NSObject {
    struct Marker: Equatable { let id: UUID; let latitude: Double; let longitude: Double }

    static let homeDistance: Float = 4.6
    /// About 150 km above the ground: a view some 80 km across on a phone, 40 km each way.
    static let closestDistance: Float = 1.021
    static let farthestDistance: Float = 7
    /// Where a place is shown when picked: a view a few hundred kilometres across, a small country.
    static let placeDistance: Float = 1.12
    /// The radius of the sharp map patch; labels are pinned to it so they sit exactly on its towns.
    static let mapRadius: Float = 1.001

    /// Screen positions of the markers on the visible side of the globe.
    private(set) var projected: [UUID: CGPoint] = [:]
    /// True when zoomed in past the whole-globe view.
    private(set) var isZoomedIn = false
    /// Screen positions of the towns and cities worth naming in view, most important first.
    private(set) var cityPoints: [CityPoint] = []
    /// True while the sharp map up close is Apple's street map, which names towns itself.
    private(set) var showsStreetMap = false
    /// Roughly how many kilometres across the view is, in steps, for how much to label.
    private(set) var viewKilometres = 20_000
    struct CityPoint: Equatable { let index: Int32; let point: CGPoint }
    @ObservationIgnored var cities: Cities? { didSet { lastProjection = nil } }
    @ObservationIgnored private var cityCandidates: [Int32] = []
    @ObservationIgnored private var lastCandidates: (center: SIMD3<Float>, distance: Float, at: CFTimeInterval)?

    @ObservationIgnored let view = SCNView(frame: .zero)
    @ObservationIgnored var markers: [Marker] = [] { didSet { if markers != oldValue { lastProjection = nil; wake() } } }
    /// What the view looked like when markers and towns were last placed on screen; while it stays the same,
    /// an idle frame skips placing them again.
    private struct ProjectionState: Equatable {
        let orientation: simd_quatf, distance: Float, size: CGSize, fit: SCNCameraProjectionDirection
    }
    @ObservationIgnored private var lastProjection: ProjectionState?
    /// Called with the coordinate of a single tap on the globe.
    @ObservationIgnored var onTap: ((Double, Double) -> Void)?
    /// Draws a sharp base map for a region, at a size in pixels, when zoomed in. Set by the app model.
    /// The last argument is how many texture pixels make a screen point, for text drawn into the map.
    /// It answers with the image, and whether it is a street map that names its own towns.
    var detailRenderer: ((BaseMap.Region, Int, Int, CGFloat) async -> (image: CGImage, street: Bool)?)? {
        get { mapPatch.render } set { mapPatch.render = newValue }
    }
    /// Fetches sharp clouds or rain for a region when zoomed in; nil for layers without close-up detail.
    var overlayDetailRenderer: ((BaseMap.Region) async -> CGImage?)? {
        didSet {
            let r = overlayDetailRenderer
            weatherPatch.render = r.map { r in { region, _, _, _ in await r(region).map { ($0, false) } } }
            weatherPatch.invalidate()
        }
    }

    @ObservationIgnored private let scene = SCNScene()
    @ObservationIgnored private let globe = SCNNode()
    @ObservationIgnored private let earth: SCNNode
    @ObservationIgnored private let overlay: SCNNode
    /// Holds the world overlay, so close zoom can hide it while a sharp patch stands in.
    @ObservationIgnored private let overlayHolder = SCNNode()
    /// The night side, a soft shadow over everything else.
    @ObservationIgnored private let night = SCNNode(geometry: GlobeController.shell(radius: 1.0024, border: false))
    @ObservationIgnored private let mapPatch: Patch
    @ObservationIgnored private let weatherPatch: Patch
    @ObservationIgnored private let cameraNode = SCNNode()
    @ObservationIgnored private var link: CADisplayLink?
    /// Whether the frame loop runs at full rate (while anything moves) or ticks over slowly (while all is still).
    @ObservationIgnored private var fullRate = true
    /// Keep the full rate until then, so a pause between gestures doesn't drop a frame.
    @ObservationIgnored private var busyUntil: CFTimeInterval = 0
    static let movingRate = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
    static let idleRate = CAFrameRateRange(minimum: 8, maximum: 15, preferred: 10)

    @ObservationIgnored private var latitude = 30.0
    @ObservationIgnored private var longitude = 0.0
    @ObservationIgnored private var distance: Float = GlobeController.homeDistance
    @ObservationIgnored private var velocity = CGPoint.zero      // degrees per second
    @ObservationIgnored private var panning = false
    @ObservationIgnored private var pinching = false
    @ObservationIgnored private var lastTick: CFTimeInterval = 0
    @ObservationIgnored private var pinchStart: Float = GlobeController.homeDistance
    @ObservationIgnored private var pinchAnchor: (lat: Double, lon: Double)?

    private struct Flight {
        let from: simd_quatf, to: simd_quatf
        let fromDistance: Float, toDistance: Float
        /// For a long way: rise to this distance, turn, and come down again.
        let peak: Float?
        let start: CFTimeInterval, duration: CFTimeInterval
    }
    @ObservationIgnored private var flight: Flight?

    @ObservationIgnored private var stillFor: CFTimeInterval = 0
    private static let detailBelow: Float = 2.5

    override init() {
        let sphere = SCNSphere(radius: 1)
        sphere.segmentCount = 160
        let m = SCNMaterial()
        m.lightingModel = .lambert
        m.diffuse.contents = UIColor(red: 0xBA / 255, green: 0xCF / 255, blue: 0xDD / 255, alpha: 1)
        m.diffuse.mipFilter = .linear
        m.diffuse.wrapS = .repeat
        sphere.materials = [m]
        earth = SCNNode(geometry: sphere)

        // The shells sit just above the ground, so even right up close they line up with it and with each other.
        let mapNode = SCNNode(geometry: Self.shell(radius: CGFloat(Self.mapRadius), border: true))
        mapNode.renderingOrder = 1
        mapPatch = Patch(node: mapNode)
        mapPatch.store = .standard

        overlay = SCNNode(geometry: Self.shell(radius: 1.0016, border: false))
        overlay.renderingOrder = 2

        let weatherNode = SCNNode(geometry: Self.shell(radius: 1.0019, border: true))
        weatherNode.renderingOrder = 3
        weatherPatch = Patch(node: weatherNode)

        super.init()

        // SCNSphere's texture mapping already puts the prime meridian on +Z, matching `position(_:_:)`.

        globe.addChildNode(earth)
        globe.addChildNode(mapPatch.node)
        overlayHolder.addChildNode(overlay)
        globe.addChildNode(overlayHolder)
        globe.addChildNode(weatherPatch.node)
        night.renderingOrder = 4
        night.geometry?.firstMaterial?.lightingModel = .constant   // shading of its own, not lit again
        globe.addChildNode(night)
        scene.rootNode.addChildNode(globe)

        let camera = SCNCamera()
        camera.fieldOfView = 30
        camera.projectionDirection = .horizontal
        camera.zNear = 0.05
        camera.zFar = 50
        cameraNode.camera = camera
        cameraNode.position = SCNVector3(0, 0, distance)
        scene.rootNode.addChildNode(cameraNode)

        let ambient = SCNNode(); ambient.light = SCNLight()
        ambient.light?.type = .ambient; ambient.light?.intensity = 720; ambient.light?.color = UIColor.white
        scene.rootNode.addChildNode(ambient)
        let key = SCNNode(); key.light = SCNLight()
        key.light?.type = .directional; key.light?.intensity = 380; key.light?.color = UIColor.white
        key.eulerAngles = SCNVector3(-0.35, -0.4, 0)
        scene.rootNode.addChildNode(key)

        view.scene = scene
        view.pointOfView = cameraNode
        view.backgroundColor = .clear
        view.isOpaque = false
        view.antialiasingMode = .multisampling4X
        // Up to 120 frames a second on ProMotion screens while the globe turns; SceneKit only draws when it changes.
        view.preferredFramesPerSecond = 120

        view.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(pan(_:))))
        view.addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(pinch(_:))))
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        view.addGestureRecognizer(doubleTap)
        let tap = UITapGestureRecognizer(target: self, action: #selector(singleTap(_:)))
        tap.require(toFail: doubleTap)
        view.addGestureRecognizer(tap)
        let twoFingerTap = UITapGestureRecognizer(target: self, action: #selector(twoFingerTap(_:)))
        twoFingerTap.numberOfTouchesRequired = 2
        view.addGestureRecognizer(twoFingerTap)

        applyOrientation()
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.preferredFrameRateRange = Self.movingRate
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    /// A transparent sphere for textures that sit on top of the earth.
    private static func shell(radius: CGFloat, border: Bool) -> SCNSphere {
        let s = SCNSphere(radius: radius)
        s.segmentCount = 160
        let o = SCNMaterial()
        o.lightingModel = .lambert
        o.diffuse.contents = UIColor.clear
        o.diffuse.mipFilter = .linear
        if border {
            // The patch covers only part of the sphere; outside it, show nothing.
            o.diffuse.wrapS = .clampToBorder
            o.diffuse.wrapT = .clampToBorder
            o.diffuse.borderColor = UIColor.clear
        } else {
            o.diffuse.wrapS = .repeat
        }
        o.transparencyMode = .aOne
        o.blendMode = .alpha
        o.writesToDepthBuffer = false
        s.materials = [o]
        return s
    }

    // MARK: Public

    func setBase(_ image: CGImage) {
        earth.geometry?.firstMaterial?.diffuse.contents = image
    }

    /// Plain sea colour shown until the base map has been drawn.
    func setSea(_ c: (UInt8, UInt8, UInt8)) {
        earth.geometry?.firstMaterial?.diffuse.contents = UIColor(red: CGFloat(c.0) / 255, green: CGFloat(c.1) / 255, blue: CGFloat(c.2) / 255, alpha: 1)
    }

    /// The night shading texture; nil hides it.
    func setNight(_ image: CGImage?) {
        night.geometry?.firstMaterial?.diffuse.contents = image ?? UIColor.clear
    }

    /// Swap the overlay at once, for the frames of a time-lapse.
    func setOverlayFrame(_ image: CGImage) {
        shownOverlay = image
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        overlay.opacity = 1
        overlay.geometry?.firstMaterial?.diffuse.contents = image
        SCNTransaction.commit()
    }

    /// The overlay picture last asked for, so asking again for the same one doesn't fade it out and back in.
    @ObservationIgnored private var shownOverlay: CGImage?

    func setOverlay(_ image: CGImage?) {
        if image === shownOverlay { return }
        shownOverlay = image
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.25
        overlay.opacity = 0
        SCNTransaction.completionBlock = { [weak self] in
            guard let self else { return }
            self.overlay.geometry?.firstMaterial?.diffuse.contents = image ?? UIColor.clear
            SCNTransaction.begin()
            SCNTransaction.animationDuration = 0.45
            self.overlay.opacity = 1
            SCNTransaction.commit()
        }
        SCNTransaction.commit()
    }

    /// Drop the close-zoom patch (for example after switching light and dark); it is redrawn when needed.
    func invalidateDetail() { mapPatch.invalidate() }

    /// Names the kind of close-up map being drawn (light or dark), so the one kept on disk from
    /// last time is only shown again when it matches.
    var detailTag: String {
        get { mapPatch.tag }
        set { if newValue != mapPatch.tag { mapPatch.tag = newValue; mapPatch.invalidate() } }
    }

    /// Drop the sharp clouds or rain (new data, or another layer); they are fetched again when needed.
    func invalidateOverlayDetail() { weatherPatch.invalidate() }

    /// Turn the globe to a place. Keeps the current zoom unless `distance` is given. A long way between two
    /// close views rises up over the globe, turns, and comes down again, rather than skimming the ground.
    func flyTo(latitude: Double, longitude: Double, distance: Float? = nil, animated: Bool = true, duration: Double? = nil) {
        wake()
        velocity = .zero
        let from = globe.simdOrientation
        let wasAt = from.inverse.act(SIMD3<Float>(0, 0, 1))
        self.latitude = min(max(latitude, -80), 80)
        self.longitude = longitude
        let target = distance.map(Self.clampDistance) ?? self.distance
        if animated && !UIAccessibility.isReduceMotionEnabled {
            let angle = Double(acos(min(max(simd_dot(simd_normalize(wasAt), Self.position(self.latitude, longitude)), -1), 1)))
            let peak = Self.flightPeak(from: self.distance, to: target, angle: angle)
            let far = Double(max(self.distance, target))
            let time = duration ?? (peak != nil ? 1.4 + 1.5 * min(angle / (.pi / 2), 1) : far < 2.5 ? 0.8 : 1.1)
            flight = Flight(from: from, to: orientation(), fromDistance: self.distance, toDistance: target, peak: peak,
                            start: CACurrentMediaTime(), duration: time)
        } else {
            flight = nil
            setDistance(target)
            applyOrientation()
        }
    }

    /// True while flying to (about) this coordinate.
    func isHeading(toLatitude lat: Double, longitude lon: Double) -> Bool {
        flight != nil && abs(latitude - min(max(lat, -80), 80)) < 0.05 && abs(Self.wrap(longitude - lon)) < 0.05
    }

    /// How high to rise between two views `angle` radians apart: enough to see both, at most the whole globe.
    /// Nil when the way is short enough to fly straight.
    static func flightPeak(from a: Float, to b: Float, angle: Double) -> Float? {
        let height = min(Float(angle) * 2.4, homeDistance - 1)
        return height > (max(a, b) - 1) * 1.3 ? 1 + height : nil
    }

    func zoom(by factor: Float) {
        if flight != nil { flight = nil; syncCenterFromOrientation() }
        let target = Self.clampDistance(1 + (distance - 1) * factor)
        flyTo(latitude: latitude, longitude: longitude, distance: target)
    }

    /// Back to the whole globe, keeping the same spot in the middle.
    func zoomOut() {
        if flight != nil { flight = nil; syncCenterFromOrientation() }
        flyTo(latitude: latitude, longitude: longitude, distance: Self.homeDistance)
    }

    // MARK: Geometry

    nonisolated private static func radians(_ d: Double) -> Float { Float(d * .pi / 180) }
    static func clampDistance(_ d: Float) -> Float { min(max(d, closestDistance), farthestDistance) }
    fileprivate static func wrap(_ lon: Double) -> Double {
        var l = lon.truncatingRemainder(dividingBy: 360)
        if l >= 180 { l -= 360 } else if l < -180 { l += 360 }
        return l
    }

    /// Unit-sphere position of a coordinate, prime meridian on +Z, north on +Y.
    nonisolated static func position(_ lat: Double, _ lon: Double) -> SIMD3<Float> {
        let la = radians(lat), lo = radians(lon)
        return SIMD3(cos(la) * sin(lo), sin(la), cos(la) * cos(lo))
    }

    /// Rotation that brings (lat, lon) to face the camera.
    private func orientation() -> simd_quatf {
        simd_quatf(angle: Self.radians(latitude), axis: [1, 0, 0]) * simd_quatf(angle: Self.radians(-longitude), axis: [0, 1, 0])
    }

    private func applyOrientation(_ q: simd_quatf? = nil) {
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        SCNTransaction.animationDuration = 0
        globe.simdOrientation = q ?? orientation()
        SCNTransaction.commit()
    }

    private func setDistance(_ d: Float) {
        distance = d
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        cameraNode.position = SCNVector3(0, 0, d)
        cameraNode.camera?.zNear = Double(Self.nearPlane(for: d))
        SCNTransaction.commit()
    }

    /// The near clipping plane: close enough that the ground (and the shells just above it) is never cut
    /// away when zoomed right in, far enough to keep depth precision.
    static func nearPlane(for distance: Float) -> Float { min(max((distance - 1.01) * 0.5, 0.002), 0.05) }

    /// A pinch scales the height above the ground, so it feels the same far out and close in.
    static func pinchDistance(start: Float, scale: CGFloat) -> Float {
        clampDistance(1 + (start - 1) / Float(max(scale, 0.01)))
    }

    /// Read the centre coordinate back from whatever orientation is showing right now.
    private func syncCenterFromOrientation() {
        let p = globe.simdOrientation.inverse.act(SIMD3<Float>(0, 0, 1))
        latitude = Double(asin(max(-1, min(1, p.y)))) * 180 / .pi
        longitude = Double(atan2(p.x, p.z)) * 180 / .pi
    }

    /// The coordinate under a point on screen, if the globe is there.
    private func coordinate(at point: CGPoint) -> (lat: Double, lon: Double)? {
        let hits = view.hitTest(point, options: [.searchMode: SCNHitTestSearchMode.all.rawValue, .ignoreHiddenNodes: false])
        guard let hit = hits.first(where: { $0.node === earth }) else { return nil }
        let p = simd_normalize(SIMD3<Float>(hit.localCoordinates))
        return (Double(asin(max(-1, min(1, p.y)))) * 180 / .pi, Double(atan2(p.x, p.z)) * 180 / .pi)
    }

    /// Half the size of the view, along the side the camera's field of view is fitted to.
    private var fittedHalf: Double {
        let b = view.bounds
        return Double(b.height < b.width * 0.85 ? b.height : b.width) / 2
    }

    /// Degrees of arc per screen point at the centre of the globe, at the current zoom.
    private var degreesPerPoint: Double {
        let half = fittedHalf
        guard half > 0 else { return 0.3 }
        // The surface at the centre is (distance - 1) from the camera.
        let pointsPerRadian = half / (Double(distance - 1) * tan(15 * .pi / 180))
        return 180 / .pi / pointsPerRadian
    }

    // MARK: Gestures

    @objc private func pan(_ g: UIPanGestureRecognizer) {
        switch g.state {
        case .began:
            wake()
            panning = true; velocity = .zero
            if flight != nil { flight = nil; syncCenterFromOrientation() }
        case .changed:
            let t = g.translation(in: view); g.setTranslation(.zero, in: view)
            let k = degreesPerPoint
            // Far out the globe turns like a ball; close in, the map follows the finger (longitude stretches with latitude).
            let close = 1 - smoothstep(1.6, 3.0, Double(distance))
            let lonScale = close / max(cos(latitude * .pi / 180), 0.3) + (1 - close)
            longitude -= Double(t.x) * k * lonScale
            latitude = min(max(latitude + Double(t.y) * k, -80), 80)
            applyOrientation()
        case .ended, .cancelled:
            panning = false
            let v = g.velocity(in: view), k = degreesPerPoint
            velocity = CGPoint(x: Double(v.x) * k, y: Double(v.y) * k)
        default: break
        }
    }

    @objc private func pinch(_ g: UIPinchGestureRecognizer) {
        switch g.state {
        case .began:
            wake()
            pinching = true; velocity = .zero
            if flight != nil { flight = nil; syncCenterFromOrientation() }
            pinchStart = distance
            pinchAnchor = coordinate(at: g.location(in: view))
        case .changed:
            let new = Self.pinchDistance(start: pinchStart, scale: g.scale)
            // Zoom around the fingers: move the centre toward (or away from) the point under them.
            if let a = pinchAnchor, distance > 1 {
                let f = 1 - Double((new - 1) / (distance - 1))
                latitude = min(max(latitude + (a.lat - latitude) * f, -80), 80)
                longitude += Self.wrap(a.lon - longitude) * f
                applyOrientation()
            }
            setDistance(new)
        default:
            pinching = false
            pinchAnchor = nil
        }
    }

    @objc private func doubleTap(_ g: UITapGestureRecognizer) {
        guard let c = coordinate(at: g.location(in: view)) else { return }
        flyTo(latitude: c.lat, longitude: c.lon, distance: 1 + (distance - 1) / 2.6)
    }

    @objc private func singleTap(_ g: UITapGestureRecognizer) {
        guard let c = coordinate(at: g.location(in: view)) else { return }
        onTap?(c.lat, c.lon)
    }

    @objc private func twoFingerTap(_ g: UITapGestureRecognizer) {
        zoom(by: 2.6)
    }

    // MARK: Frame loop: motion, close-zoom detail and label positions

    @objc private func tick(_ link: CADisplayLink) {
        let dt = lastTick == 0 ? 1 / 60 : min(link.timestamp - lastTick, 1 / 20)
        lastTick = link.timestamp

        if let f = flight, let peak = f.peak {
            let t = min((link.timestamp - f.start) / f.duration, 1)
            // Turn mostly while high up; rise in the first half and come down in the second, evenly in height.
            applyOrientation(simd_slerp(f.from, f.to, Float(smoothstep(0.12, 0.88, t))))
            let a = log(f.fromDistance - 1), p = log(peak - 1), b = log(f.toDistance - 1)
            let h = t < 0.5 ? a + (p - a) * Float(smoothstep(0, 0.5, t)) : p + (b - p) * Float(smoothstep(0.5, 1, t))
            setDistance(1 + exp(h))
            if t >= 1 { flight = nil }
        } else if let f = flight {
            let t = min((link.timestamp - f.start) / f.duration, 1)
            let eased = Float(t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2)
            applyOrientation(simd_slerp(f.from, f.to, eased))
            if f.fromDistance != f.toDistance {
                // Interpolate height above the surface, so zooming feels even at every scale.
                let a = f.fromDistance - 1, b = f.toDistance - 1
                setDistance(1 + a * pow(b / a, eased))
            }
            if t >= 1 { flight = nil }
        } else if !panning, abs(velocity.x) + abs(velocity.y) > 0.5 {
            longitude -= velocity.x * dt
            latitude = min(max(latitude + velocity.y * dt, -80), 80)
            applyOrientation()
            let decay = pow(0.04, dt)   // lose most speed in about a second
            velocity = CGPoint(x: velocity.x * decay, y: velocity.y * decay)
        }

        // Fit the field of view to the shorter side so the globe never clips.
        let fit: SCNCameraProjectionDirection = view.bounds.height < view.bounds.width * 0.85 ? .vertical : .horizontal
        if let camera = cameraNode.camera, camera.projectionDirection != fit { camera.projectionDirection = fit }

        let zoomed = distance < Self.homeDistance * 0.8
        if zoomed != isZoomedIn { isZoomedIn = zoomed }

        let fading = updateDetail(dt: dt)
        let moving = flight != nil || panning || pinching || abs(velocity.x) + abs(velocity.y) > 0.5
        if moving || fading { busyUntil = link.timestamp + 0.5 }
        setFullRate(link.timestamp < busyUntil)

        // A point is in front of the horizon when its depth toward the camera exceeds 1 / distance.
        let horizon = 1 / distance + 0.01
        let q = globe.simdOrientation
        // Nothing has moved since the last frame: the markers and towns are where they were.
        let state = ProjectionState(orientation: q, distance: distance, size: view.bounds.size, fit: fit)
        guard state != lastProjection else { return }
        var next: [UUID: CGPoint] = [:]
        for m in markers {
            let p = q.act(Self.position(m.latitude, m.longitude))
            guard p.z > horizon else { continue }
            next[m.id] = screenPoint(p)
        }
        if changed(next) { projected = next }

        // Only once the towns were picked for this very view can later idle frames skip it all.
        let settled = updateCities(q: q, horizon: horizon, now: link.timestamp)
        lastProjection = settled ? state : nil
    }

    /// Run the frame loop at full rate now, for something about to move.
    private func wake() {
        busyUntil = CACurrentMediaTime() + 0.5
        setFullRate(true)
    }

    /// While nothing moves, a few ticks a second are enough to notice a patch arriving or a marker added;
    /// the display link then stops waking the CPU 60–120 times a second for nothing.
    private func setFullRate(_ on: Bool) {
        guard on != fullRate else { return }
        fullRate = on
        link?.preferredFrameRateRange = on ? Self.movingRate : Self.idleRate
    }

    /// Where a point on the unit sphere (already turned with the globe) lands on screen, on the map shell.
    private func screenPoint(_ p: SIMD3<Float>) -> CGPoint {
        let s = view.projectPoint(SCNVector3(p * Self.mapRadius))
        return CGPoint(x: CGFloat(s.x), y: CGFloat(s.y))
    }

    /// The width of the view across the middle, in kilometres.
    private var viewWidthKilometres: Double {
        degreesPerPoint * Double(view.bounds.width) * 111.2
    }

    /// Pick the towns worth naming a few times a second, and place them on screen every frame.
    /// True when the towns were picked for exactly this view (or there are none to pick).
    @discardableResult
    private func updateCities(q: simd_quatf, horizon: Float, now: CFTimeInterval) -> Bool {
        guard let cities, view.bounds.width > 0 else { return cities == nil }
        let center = q.inverse.act(SIMD3<Float>(0, 0, 1))
        let stale = lastCandidates.map { last in
            now - last.at > 0.25 && (simd_distance(last.center, center) > 1e-5 || abs(last.distance - distance) > 1e-5)
        } ?? true
        if stale {
            lastCandidates = (center, distance, now)
            let b = view.bounds
            let horizonDeg = Double(acos(min(1 / distance, 1))) * 180 / .pi
            let radius = min(degreesPerPoint * Double(hypot(b.width, b.height)) / 2, horizonDeg)
            let lat = Double(asin(max(-1, min(1, center.y)))) * 180 / .pi, lon = Double(atan2(center.x, center.z)) * 180 / .pi
            cityCandidates = cities.near(latitude: lat, longitude: lon, radius: radius, limit: 160)
            let km = Int(viewWidthKilometres)
            // In steps, so the labels redraw only when the scale really changes.
            let stepped = km < 2000 ? (km / 25) * 25 : (km / 500) * 500
            if stepped != viewKilometres { viewKilometres = stepped }
        }
        let b = view.bounds.insetBy(dx: -20, dy: -20)
        var next: [CityPoint] = []
        next.reserveCapacity(cityCandidates.count)
        for i in cityCandidates {
            let p = q.act(cities.positions[Int(i)])
            guard p.z > horizon else { continue }
            let pt = screenPoint(p)
            if b.contains(pt) { next.append(CityPoint(index: i, point: pt)) }
        }
        if citiesChanged(next) { cityPoints = next }
        return lastCandidates.map { simd_distance($0.center, center) <= 1e-5 && abs($0.distance - distance) <= 1e-5 } ?? false
    }

    private func citiesChanged(_ next: [CityPoint]) -> Bool {
        guard next.count == cityPoints.count else { return true }
        for (a, b) in zip(next, cityPoints) {
            if a.index != b.index || abs(a.point.x - b.point.x) > 0.25 || abs(a.point.y - b.point.y) > 0.25 { return true }
        }
        return false
    }

    private func changed(_ next: [UUID: CGPoint]) -> Bool {
        guard next.count == projected.count else { return true }
        for (id, p) in next {
            guard let old = projected[id] else { return true }
            if abs(old.x - p.x) > 0.25 || abs(old.y - p.y) > 0.25 { return true }
        }
        return false
    }

    // MARK: Close-zoom detail

    /// Once the globe settles while zoomed in, draw a sharp map and fetch sharp weather for the
    /// area in view, and lay them over the (much coarser) whole-world textures.
    /// True while a patch or the world overlay is still fading in or out.
    @discardableResult
    private func updateDetail(dt: CFTimeInterval) -> Bool {
        let moving = flight != nil || panning || pinching || abs(velocity.x) + abs(velocity.y) > 0.5
        stillFor = moving ? 0 : stillFor + dt

        let close = distance < Self.detailBelow
        if close, stillFor > 0.15 {
            if flight == nil && !panning { syncCenterFromOrientation() }
            let want = wantedRegion()
            for patch in [mapPatch, weatherPatch] where patch.needsNew(want.region) { patch.request(want.region, want.width, want.height, want.scale) }
        }

        // On a long flight the patches belong to where it left; let them go at once rather than hang as a square.
        let shown = distance < Self.detailBelow + 0.2 && flight?.peak == nil
        // Zoomed out past what a patch covers, it would hang as a square until the next is drawn: hide it.
        let viewSpan = degreesPerPoint * Double(view.bounds.height)
        func covers(_ p: Patch) -> Bool { (p.region.map { $0.north - $0.south } ?? 0) > min(viewSpan, 80) * 0.95 }
        let street = shown && mapPatch.region != nil && mapPatch.street && covers(mapPatch)
        if street != showsStreetMap { showsStreetMap = street }
        let k = min(1, dt * (flight?.peak != nil ? 14 : 7))
        var fading = fade(mapPatch.node, to: shown && mapPatch.region != nil && covers(mapPatch) ? 1 : 0, k)
        let sharpWeather = shown && weatherPatch.region != nil && covers(weatherPatch)
        fading = fade(weatherPatch.node, to: sharpWeather ? 1 : 0, k) || fading
        fading = fade(overlayHolder, to: sharpWeather ? 0 : 1, k) || fading
        return fading
    }

    /// Move a node's opacity a step toward a target; false when it is already there.
    private func fade(_ node: SCNNode, to target: CGFloat, _ k: Double) -> Bool {
        let o = node.opacity
        guard abs(o - target) > 0.001 else { return false }
        SCNTransaction.begin(); SCNTransaction.disableActions = true
        node.opacity = abs(o - target) < 0.01 ? target : o + (target - o) * k
        SCNTransaction.commit()
        return true
    }

    /// A bit more than is on screen, so some panning stays sharp, at about one texture pixel per screen pixel.
    private func wantedRegion() -> (region: BaseMap.Region, width: Int, height: Int, scale: CGFloat) {
        let b = view.bounds, k = degreesPerPoint, cover = 1.6
        let cosLat = max(cos(latitude * .pi / 180), 0.25)
        let region = Self.detailRegion(latitude: latitude, longitude: longitude,
                                       latHalf: k * Double(b.height) / 2 * cover, lonHalf: k * Double(b.width) / 2 * cover / cosLat)
        // Pixels for what the region really covers (it is capped far out), at the screen's scale, at most 4096 on a side.
        let scale = Double(view.contentScaleFactor)
        var w = (region.east - region.west) * cosLat / k * scale, h = (region.north - region.south) / k * scale
        let fit = min(1, 4096 / max(w, h)); w *= fit; h *= fit
        return (region, max(Int(w), 64), max(Int(h), 64), CGFloat(scale * fit))
    }

    /// The area a close-zoom patch covers around a centre, `halfSpan` degrees of latitude each way.
    static func detailRegion(latitude lat: Double, longitude: Double, halfSpan: Double) -> BaseMap.Region {
        detailRegion(latitude: lat, longitude: longitude, latHalf: halfSpan, lonHalf: halfSpan / max(cos(lat * .pi / 180), 0.25))
    }

    /// The area a close-zoom patch covers around a centre, so many degrees each way.
    static func detailRegion(latitude lat: Double, longitude: Double, latHalf: Double, lonHalf: Double) -> BaseMap.Region {
        let latHalf = min(max(latHalf, 0.25), 40)
        let lon = wrap(longitude)
        let lonHalf = min(max(lonHalf, 0.25), 90)
        // Clamped at the date line, so what is drawn and where it is laid down always agree.
        return BaseMap.Region(south: max(lat - latHalf, -89.9), north: min(lat + latHalf, 89.9),
                              west: lon - lonHalf, east: lon + lonHalf).clamped
    }

    /// One sharp texture for part of the globe, laid on its own transparent shell.
    @MainActor private final class Patch {
        let node: SCNNode
        var render: ((BaseMap.Region, Int, Int, CGFloat) async -> (image: CGImage, street: Bool)?)?
        private(set) var region: BaseMap.Region?
        private(set) var street = false
        private var pending = false
        private var generation = 0
        private var lastTry: (region: BaseMap.Region, at: Date)?
        /// Where the last drawn patch is kept between launches, and under which name; nil keeps nothing.
        var store: PatchStore?
        var tag = ""
        private var triedStore = false

        init(node: SCNNode) { self.node = node; node.opacity = 0 }

        func invalidate() {
            generation += 1
            region = nil; pending = false; lastTry = nil; street = false; triedStore = false
        }

        /// True when the wanted area has moved away from (or zoomed past) what this patch covers.
        func needsNew(_ want: BaseMap.Region) -> Bool {
            guard render != nil, !pending else { return false }
            if let t = lastTry, region == nil, Date().timeIntervalSince(t.at) < 15, !differs(t.region, want) { return false }
            guard let cur = region else { return true }
            return differs(cur, want)
        }

        private func differs(_ cur: BaseMap.Region, _ want: BaseMap.Region) -> Bool {
            let latSpan = cur.north - cur.south, wantSpan = want.north - want.south
            if latSpan > wantSpan * 1.6 || latSpan < wantSpan * 0.8 { return true }   // zoomed in or out since
            let lonSpan = cur.east - cur.west
            let dLat = (want.north + want.south) / 2 - (cur.north + cur.south) / 2
            let dLon = GlobeController.wrap((want.west + want.east) / 2 - (cur.east + cur.west) / 2)
            return abs(dLat) > latSpan * 0.14 || abs(dLon) > lonSpan * 0.14
        }

        func request(_ want: BaseMap.Region, _ width: Int, _ height: Int, _ scale: CGFloat) {
            guard let render else { return }
            pending = true
            lastTry = (want, Date())
            let generation = self.generation, tag = self.tag
            // The first time, try the patch kept from last time: it shows at once if it still fits the view.
            let kept = region == nil && !triedStore ? store : nil
            triedStore = true
            Task { [weak self] in
                if let kept, let entry = await Task.detached(priority: .userInitiated, operation: { kept.load(tag: tag) }).value {
                    guard let self, generation == self.generation else { return }
                    if !self.differs(entry.region, want) {
                        self.pending = false
                        self.show(entry.image, entry.region); self.street = entry.street
                        return
                    }
                }
                let image = await render(want, width, height, scale)
                guard let self, generation == self.generation else { return }
                self.pending = false
                guard let image else { return }
                self.show(image.image, want); self.street = image.street
                if let store = self.store {
                    let picture = image.image, street = image.street
                    Task.detached(priority: .utility) { store.save(picture, region: want, street: street, tag: tag) }
                }
            }
        }

        private func show(_ image: CGImage, _ r: BaseMap.Region) {
            // Map the sphere's texture coordinates (u: longitude, v: latitude from the north) onto the patch.
            let u0 = (r.west + 180) / 360, uw = (r.east - r.west) / 360
            let v0 = (90 - r.north) / 180, vh = (r.north - r.south) / 180
            var m = SCNMatrix4Identity
            m.m11 = Float(1 / uw); m.m22 = Float(1 / vh)
            m.m41 = Float(-u0 / uw); m.m42 = Float(-v0 / vh)
            guard let material = node.geometry?.firstMaterial else { return }
            SCNTransaction.begin(); SCNTransaction.disableActions = true
            material.diffuse.contents = image
            material.diffuse.contentsTransform = m
            SCNTransaction.commit()
            region = r
        }
    }
}

struct GlobeView: UIViewRepresentable {
    let controller: GlobeController
    func makeUIView(context: Context) -> SCNView { controller.view }
    func updateUIView(_ uiView: SCNView, context: Context) {}
}
