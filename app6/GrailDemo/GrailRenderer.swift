import Foundation
import Metal
import MetalKit
import simd
import QuartzCore

private struct CityVertex {
    var position: SIMD3<Float>
    var normal: SIMD3<Float>
}

private struct CityInstance {
    // center.x, center.y, center.z, height
    var positionHeight: SIMD4<Float>
    // baseColor.r, baseColor.g, baseColor.b, width
    var colorWidth: SIMD4<Float>
}

private struct FrameUniforms {
    var viewProjection: simd_float4x4
    var cameraAndTime: SIMD4<Float>
}

final class GrailRenderer: NSObject, MTKViewDelegate {
    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let renderPipeline: MTLRenderPipelineState
    private let depthState: MTLDepthStencilState
    private let vertexBuffer: MTLBuffer
    private let instanceBuffer: MTLBuffer
    private let instanceCount: Int
    private var cameraPosition = SIMD3<Float>(0, 9, 19)
    private var yaw: Float = 0
    private var pitch: Float = -0.18
    private var movement = SIMD2<Float>.zero
    private var pendingLook = SIMD2<Float>.zero
    private var lastTime = CACurrentMediaTime()
    private var fpsAccumulator: Float = 0
    private var fpsFrames = 0
    private var statsTimer: Float = 0
    private var wireframeEnabled = false
    var onStats: ((Double, Int) -> Void)?
    var wireframe: Bool {
        get { wireframeEnabled }
        set { wireframeEnabled = newValue }
    }

    init?(view: MTKView) {
        guard let device = view.device,
              let commandQueue = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary(),
              let vertexFunction = library.makeFunction(name: "cityVertex"),
              let fragmentFunction = library.makeFunction(name: "cityFragment") else { return nil }

        self.device = device
        self.commandQueue = commandQueue
        let (vertices, instances) = Self.makeCity()
        self.instanceCount = instances.count
        guard let vb = device.makeBuffer(bytes: vertices,
                                         length: vertices.count * MemoryLayout<CityVertex>.stride,
                                         options: .storageModeShared),
              let ib = device.makeBuffer(bytes: instances,
                                         length: instances.count * MemoryLayout<CityInstance>.stride,
                                         options: .storageModeShared) else { return nil }
        self.vertexBuffer = vb
        self.instanceBuffer = ib

        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.label = "Grail · single instanced city pass"
        descriptor.vertexFunction = vertexFunction
        descriptor.fragmentFunction = fragmentFunction
        descriptor.colorAttachments[0].pixelFormat = view.colorPixelFormat
        descriptor.depthAttachmentPixelFormat = view.depthStencilPixelFormat
        let vertexDescriptor = MTLVertexDescriptor()
        vertexDescriptor.attributes[0].format = .float3
        vertexDescriptor.attributes[0].offset = 0
        vertexDescriptor.attributes[0].bufferIndex = 0
        vertexDescriptor.attributes[1].format = .float3
        vertexDescriptor.attributes[1].offset = MemoryLayout<SIMD3<Float>>.stride
        vertexDescriptor.attributes[1].bufferIndex = 0
        vertexDescriptor.layouts[0].stride = MemoryLayout<CityVertex>.stride
        descriptor.vertexDescriptor = vertexDescriptor
        do {
            self.renderPipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            print("Grail pipeline creation failed: \(error)")
            return nil
        }
        let depthDescriptor = MTLDepthStencilDescriptor()
        depthDescriptor.depthCompareFunction = .lessEqual
        depthDescriptor.isDepthWriteEnabled = true
        guard let depthState = device.makeDepthStencilState(descriptor: depthDescriptor) else { return nil }
        self.depthState = depthState
        super.init()
    }

    func setMovement(_ value: SIMD2<Float>) {
        movement = SIMD2(min(1, max(-1, value.x)), min(1, max(-1, value.y)))
    }

    func addLookDelta(_ value: SIMD2<Float>) {
        pendingLook += value
    }

    func resetCamera() {
        cameraPosition = SIMD3<Float>(0, 9, 19)
        yaw = 0
        pitch = -0.18
        pendingLook = .zero
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let drawable = view.currentDrawable,
              let pass = view.currentRenderPassDescriptor,
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        let now = CACurrentMediaTime()
        let dt = Float(min(now - lastTime, 1.0 / 20.0))
        lastTime = now
        updateCamera(dt: dt)

        let aspect = Float(max(1, view.drawableSize.width)) / Float(max(1, view.drawableSize.height))
        var uniforms = FrameUniforms(viewProjection: Self.perspective(aspect: aspect) * Self.viewMatrix(eye: cameraPosition, yaw: yaw, pitch: pitch),
                                     cameraAndTime: SIMD4(cameraPosition.x, cameraPosition.y, cameraPosition.z, Float(now)))

        encoder.label = "Grail · one call for the whole city"
        encoder.setRenderPipelineState(renderPipeline)
        encoder.setDepthStencilState(depthState)
        encoder.setCullMode(.back)
        encoder.setFrontFacing(.counterClockwise)
        encoder.setTriangleFillMode(wireframeEnabled ? .lines : .fill)
        encoder.setVertexBuffer(vertexBuffer, offset: 0, index: 0)
        encoder.setVertexBuffer(instanceBuffer, offset: 0, index: 1)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<FrameUniforms>.stride, index: 2)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<FrameUniforms>.stride, index: 2)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 36, instanceCount: instanceCount)
        encoder.endEncoding()
        commandBuffer.present(drawable)
        commandBuffer.commit()

        fpsAccumulator += dt > 0 ? 1 / dt : 0
        fpsFrames += 1
        statsTimer += dt
        if statsTimer >= 0.35 {
            let fps = fpsAccumulator / Float(max(1, fpsFrames))
            onStats?(Double(fps), instanceCount)
            fpsAccumulator = 0
            fpsFrames = 0
            statsTimer = 0
        }
    }

    private func updateCamera(dt: Float) {
        yaw -= pendingLook.x * 0.0042
        pitch = min(0.55, max(-0.72, pitch - pendingLook.y * 0.0032))
        pendingLook = .zero
        let forward = SIMD3<Float>(sin(yaw), 0, -cos(yaw))
        let right = SIMD3<Float>(cos(yaw), 0, sin(yaw))
        let speed: Float = 18
        cameraPosition += (forward * -movement.y + right * movement.x) * speed * dt
        cameraPosition.y = min(38, max(3, cameraPosition.y))
    }

    private static func makeCity() -> ([CityVertex], [CityInstance]) {
        var vertices: [CityVertex] = []
        vertices.reserveCapacity(36)
        let faces: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)] = [
            (SIMD3(-0.5, -0.5,  0.5), SIMD3( 0.5, -0.5,  0.5), SIMD3( 0.5,  0.5,  0.5), SIMD3(-0.5,  0.5,  0.5), SIMD3(0, 0, 1)),
            (SIMD3( 0.5, -0.5, -0.5), SIMD3(-0.5, -0.5, -0.5), SIMD3(-0.5,  0.5, -0.5), SIMD3( 0.5,  0.5, -0.5), SIMD3(0, 0, -1)),
            (SIMD3( 0.5, -0.5,  0.5), SIMD3( 0.5, -0.5, -0.5), SIMD3( 0.5,  0.5, -0.5), SIMD3( 0.5,  0.5,  0.5), SIMD3(1, 0, 0)),
            (SIMD3(-0.5, -0.5, -0.5), SIMD3(-0.5, -0.5,  0.5), SIMD3(-0.5,  0.5,  0.5), SIMD3(-0.5,  0.5, -0.5), SIMD3(-1, 0, 0)),
            (SIMD3(-0.5,  0.5,  0.5), SIMD3( 0.5,  0.5,  0.5), SIMD3( 0.5,  0.5, -0.5), SIMD3(-0.5,  0.5, -0.5), SIMD3(0, 1, 0)),
            (SIMD3(-0.5, -0.5, -0.5), SIMD3( 0.5, -0.5, -0.5), SIMD3( 0.5, -0.5,  0.5), SIMD3(-0.5, -0.5,  0.5), SIMD3(0, -1, 0))
        ]
        for face in faces {
            let (a, b, c, d, normal) = face
            for p in [a, b, c, a, c, d] { vertices.append(CityVertex(position: p, normal: normal)) }
        }

        var instances: [CityInstance] = []
        let half = 34
        let spacing: Float = 4.1
        for z in -half...half {
            for x in -half...half {
                // A wide avenue grid creates readable sightlines without hand-authored LODs.
                if (x % 9 == 0) || (z % 9 == 0) { continue }
                let seed = hash(x &* 92821 &+ z &* 68917)
                let width = 1.15 + unit(seed ^ 0xA511E9B3) * 1.35
                let height = 3.5 + pow(unit(seed ^ 0x63D83595), 2.2) * 52
                let px = Float(x) * spacing + (unit(seed ^ 0x9E3779B9) - 0.5) * 0.45
                let pz = Float(z) * spacing + (unit(seed ^ 0x85EBCA6B) - 0.5) * 0.45
                let tint = unit(seed ^ 0xC2B2AE35)
                let color = SIMD4<Float>(0.12 + tint * 0.15,
                                         0.21 + unit(seed ^ 0x27D4EB2F) * 0.19,
                                         0.32 + unit(seed ^ 0x165667B1) * 0.26,
                                         width)
                instances.append(CityInstance(positionHeight: SIMD4(px, height * 0.5 - 0.12, pz, height), colorWidth: color))
            }
        }
        // A single ground instance shares the same cube and draw call.
        instances.append(CityInstance(positionHeight: SIMD4(0, -0.32, 0, 0.35),
                                      colorWidth: SIMD4(0.045, 0.075, 0.095, 300)))
        return (vertices, instances)
    }

    private static func hash(_ value: Int) -> UInt32 {
        var x = UInt32(truncatingIfNeeded: value)
        x ^= x >> 16
        x &*= 0x7feb352d
        x ^= x >> 15
        x &*= 0x846ca68b
        x ^= x >> 16
        return x
    }

    private static func unit(_ value: UInt32) -> Float {
        Float(value & 0x00FF_FFFF) / Float(0x0100_0000)
    }

    private static func perspective(aspect: Float) -> simd_float4x4 {
        let fov: Float = 62 * .pi / 180
        let y = 1 / tan(fov * 0.5)
        let x = y / max(0.1, aspect)
        let near: Float = 0.08
        let far: Float = 420
        let z = far / (near - far)
        return simd_float4x4(columns: (
            SIMD4(x, 0, 0, 0),
            SIMD4(0, y, 0, 0),
            SIMD4(0, 0, z, -1),
            SIMD4(0, 0, near * z, 0)
        ))
    }

    private static func viewMatrix(eye: SIMD3<Float>, yaw: Float, pitch: Float) -> simd_float4x4 {
        let forward = simd_normalize(SIMD3<Float>(sin(yaw) * cos(pitch), sin(pitch), -cos(yaw) * cos(pitch)))
        let zAxis = -forward
        let xAxis = simd_normalize(simd_cross(SIMD3<Float>(0, 1, 0), zAxis))
        let yAxis = simd_cross(zAxis, xAxis)
        return simd_float4x4(columns: (
            SIMD4(xAxis.x, yAxis.x, zAxis.x, 0),
            SIMD4(xAxis.y, yAxis.y, zAxis.y, 0),
            SIMD4(xAxis.z, yAxis.z, zAxis.z, 0),
            SIMD4(-simd_dot(xAxis, eye), -simd_dot(yAxis, eye), -simd_dot(zAxis, eye), 1)
        ))
    }
}
