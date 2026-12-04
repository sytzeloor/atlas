import SceneKit
import SwiftUI
import UIKit
import simd

/// Owns the SceneKit globe: the textured earth, a transparent weather overlay shell,
/// drag to turn (with a little inertia), pinch to zoom, and fly-to animations.
/// Publishes where each marker sits on screen so SwiftUI can draw crisp labels on top.
@MainActor @Observable
final class GlobeController: NSObject {
    struct Marker: Equatable { let id: UUID; let latitude: Double; let longitude: Double }

    /// Screen positions of the markers on the visible side of the globe.
    private(set) var projected: [UUID: CGPoint] = [:]

    @ObservationIgnored let view = SCNView(frame: .zero)
    @ObservationIgnored var markers: [Marker] = []

    @ObservationIgnored private let scene = SCNScene()
    @ObservationIgnored private let globe = SCNNode()
    @ObservationIgnored private let earth: SCNNode
    @ObservationIgnored private let overlay: SCNNode
    @ObservationIgnored private let cameraNode = SCNNode()
    @ObservationIgnored private var link: CADisplayLink?

    @ObservationIgnored private var latitude = 30.0
    @ObservationIgnored private var longitude = 0.0
    @ObservationIgnored private var distance: Float = 4.6
    @ObservationIgnored private var velocity = CGPoint.zero      // degrees per second
    @ObservationIgnored private var panning = false
    @ObservationIgnored private var lastTick: CFTimeInterval = 0
    @ObservationIgnored private var pinchStart: Float = 4.6
    @ObservationIgnored private var flight: (from: simd_quatf, to: simd_quatf, start: CFTimeInterval, duration: CFTimeInterval)?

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

        let shell = SCNSphere(radius: 1.006)
        shell.segmentCount = 160
        let o = SCNMaterial()
        o.lightingModel = .lambert
        o.diffuse.contents = UIColor.clear
        o.diffuse.mipFilter = .linear
        o.diffuse.wrapS = .repeat
        o.transparencyMode = .aOne
        o.blendMode = .alpha
        o.writesToDepthBuffer = false
        shell.materials = [o]
        overlay = SCNNode(geometry: shell)
        overlay.renderingOrder = 1

        super.init()

        // SCNSphere's texture mapping already puts the prime meridian on +Z, matching `position(_:_:)`.

        globe.addChildNode(earth)
        globe.addChildNode(overlay)
        scene.rootNode.addChildNode(globe)

        let camera = SCNCamera()
        camera.fieldOfView = 30
        camera.projectionDirection = .horizontal
        camera.zNear = 0.1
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
        view.preferredFramesPerSecond = 60

        view.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(pan(_:))))
        view.addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(pinch(_:))))

        applyOrientation()
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    // MARK: Public

    func setBase(_ image: CGImage) {
        earth.geometry?.firstMaterial?.diffuse.contents = image
    }

    /// Plain sea colour shown until the base map has been drawn.
    func setSea(_ c: (UInt8, UInt8, UInt8)) {
        earth.geometry?.firstMaterial?.diffuse.contents = UIColor(red: CGFloat(c.0) / 255, green: CGFloat(c.1) / 255, blue: CGFloat(c.2) / 255, alpha: 1)
    }

    func setOverlay(_ image: CGImage?) {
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

    func flyTo(latitude: Double, longitude: Double, animated: Bool = true) {
        velocity = .zero
        let from = globe.simdOrientation
        self.latitude = min(max(latitude, -80), 80)
        self.longitude = longitude
        if animated && !UIAccessibility.isReduceMotionEnabled {
            flight = (from, orientation(), CACurrentMediaTime(), 1.1)
        } else {
            flight = nil
            applyOrientation()
        }
    }

    // MARK: Geometry

    private static func radians(_ d: Double) -> Float { Float(d * .pi / 180) }

    /// Unit-sphere position of a coordinate, prime meridian on +Z, north on +Y.
    static func position(_ lat: Double, _ lon: Double) -> SIMD3<Float> {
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

    /// Read the centre coordinate back from whatever orientation is showing right now.
    private func syncCenterFromOrientation() {
        let p = globe.simdOrientation.inverse.act(SIMD3<Float>(0, 0, 1))
        latitude = Double(asin(max(-1, min(1, p.y)))) * 180 / .pi
        longitude = Double(atan2(p.x, p.z)) * 180 / .pi
    }

    /// Degrees of arc per screen point at the current zoom.
    private var degreesPerPoint: Double {
        let half = Double(view.bounds.height < view.bounds.width * 0.85 ? view.bounds.height : view.bounds.width) / 2
        guard half > 0 else { return 0.3 }
        let radiusPoints = half / (Double(distance) * tan(15 * .pi / 180))
        return 180 / .pi / radiusPoints
    }

    // MARK: Gestures

    @objc private func pan(_ g: UIPanGestureRecognizer) {
        switch g.state {
        case .began:
            panning = true; velocity = .zero
            if flight != nil { flight = nil; syncCenterFromOrientation() }
        case .changed:
            let t = g.translation(in: view); g.setTranslation(.zero, in: view)
            let k = degreesPerPoint
            longitude -= Double(t.x) * k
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
        if g.state == .began { pinchStart = distance }
        distance = min(max(pinchStart / Float(g.scale), 1.7), 7)
        cameraNode.position = SCNVector3(0, 0, distance)
    }

    // MARK: Frame loop: inertia and label positions

    @objc private func tick(_ link: CADisplayLink) {
        let dt = lastTick == 0 ? 1 / 60 : min(link.timestamp - lastTick, 1 / 20)
        lastTick = link.timestamp

        if let f = flight {
            let t = min((link.timestamp - f.start) / f.duration, 1)
            let eased = Float(t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2)
            applyOrientation(simd_slerp(f.from, f.to, eased))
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

        let q = globe.simdOrientation
        var next: [UUID: CGPoint] = [:]
        for m in markers {
            let p = q.act(Self.position(m.latitude, m.longitude))
            guard p.z > 0.12 else { continue }
            let s = view.projectPoint(SCNVector3(p.x, p.y, p.z))
            next[m.id] = CGPoint(x: CGFloat(s.x), y: CGFloat(s.y))
        }
        if changed(next) { projected = next }
    }

    private func changed(_ next: [UUID: CGPoint]) -> Bool {
        guard next.count == projected.count else { return true }
        for (id, p) in next {
            guard let old = projected[id] else { return true }
            if abs(old.x - p.x) > 0.25 || abs(old.y - p.y) > 0.25 { return true }
        }
        return false
    }
}

struct GlobeView: UIViewRepresentable {
    let controller: GlobeController
    func makeUIView(context: Context) -> SCNView { controller.view }
    func updateUIView(_ uiView: SCNView, context: Context) {}
}
