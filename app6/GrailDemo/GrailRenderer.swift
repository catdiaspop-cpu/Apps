import Foundation
import Metal
import MetalKit
import simd
import QuartzCore

private struct TerrainVertex {
    // xyz + material selector; 0 = faceted terrain, 1 = ocean surface.
    var positionMaterial: SIMD4<Float>
    var normal: SIMD4<Float>
}

private struct FrameUniforms {
    var viewProjection: simd_float4x4
    var cameraAndTime: SIMD4<Float>
}

final class GrailRenderer: NSObject, MTKViewDelegate {
    private let commandQueue: MTLCommandQueue
    private let renderPipeline: MTLRenderPipelineState
    private let terrainDepthState: MTLDepthStencilState
    private let waterDepthState: MTLDepthStencilState
    private let terrainBuffer: MTLBuffer
    private let terrainVertexCount: Int
    private let triangleCount: Int

    private var cameraPosition = SIMD3<Float>(0, 17, 32)
    private var yaw: Float = 0
    private var pitch: Float = -0.28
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
              let vertexFunction = library.makeFunction(name: "terrainVertex"),
              let fragmentFunction = library.makeFunction(name: "terrainFragment") else { return nil }
        self.commandQueue = commandQueue

        let (vertices, terrainVertexCount, triangleCount) = Self.makeWorld()
        self.terrainVertexCount = terrainVertexCount
        self.triangleCount = triangleCount
        guard let buffer = device.makeBuffer(bytes: vertices,
                                             length: vertices.count * MemoryLayout<TerrainVertex>.stride,
                                             options: .storageModeShared) else { return nil }
        self.terrainBuffer = buffer

        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.label = "GRAIL · faceted terrain + procedural ocean"
        descriptor.vertexFunction = vertexFunction
        descriptor.fragmentFunction = fragmentFunction
        descriptor.colorAttachments[0].pixelFormat = view.colorPixelFormat
        descriptor.depthAttachmentPixelFormat = view.depthStencilPixelFormat
        let color = descriptor.colorAttachments[0]!
        color.isBlendingEnabled = true
        color.rgbBlendOperation = .add
        color.alphaBlendOperation = .add
        color.sourceRGBBlendFactor = .sourceAlpha
        color.destinationRGBBlendFactor = .oneMinusSourceAlpha
        color.sourceAlphaBlendFactor = .one
        color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        let vertexDescriptor = MTLVertexDescriptor()
        vertexDescriptor.attributes[0].format = .float4
        vertexDescriptor.attributes[0].offset = 0
        vertexDescriptor.attributes[0].bufferIndex = 0
        vertexDescriptor.attributes[1].format = .float4
        vertexDescriptor.attributes[1].offset = MemoryLayout<SIMD4<Float>>.stride
        vertexDescriptor.attributes[1].bufferIndex = 0
        vertexDescriptor.layouts[0].stride = MemoryLayout<TerrainVertex>.stride
        descriptor.vertexDescriptor = vertexDescriptor
        do {
            self.renderPipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            print("GRAIL terrain pipeline failed: \(error)")
            return nil
        }

        let terrainDepthDescriptor = MTLDepthStencilDescriptor()
        terrainDepthDescriptor.depthCompareFunction = .lessEqual
        terrainDepthDescriptor.isDepthWriteEnabled = true
        guard let terrainDepthState = device.makeDepthStencilState(descriptor: terrainDepthDescriptor) else { return nil }
        self.terrainDepthState = terrainDepthState

        let waterDepthDescriptor = MTLDepthStencilDescriptor()
        waterDepthDescriptor.depthCompareFunction = .lessEqual
        waterDepthDescriptor.isDepthWriteEnabled = false
        guard let waterDepthState = device.makeDepthStencilState(descriptor: waterDepthDescriptor) else { return nil }
        self.waterDepthState = waterDepthState
        super.init()
    }

    func setMovement(_ value: SIMD2<Float>) {
        movement = SIMD2(min(1, max(-1, value.x)), min(1, max(-1, value.y)))
    }

    func addLookDelta(_ value: SIMD2<Float>) {
        pendingLook += value
    }

    func resetCamera() {
        cameraPosition = SIMD3<Float>(0, 17, 32)
        yaw = 0
        pitch = -0.28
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
        var uniforms = FrameUniforms(
            viewProjection: Self.perspective(aspect: aspect) * Self.viewMatrix(eye: cameraPosition, yaw: yaw, pitch: pitch),
            cameraAndTime: SIMD4(cameraPosition.x, cameraPosition.y, cameraPosition.z, Float(now))
        )

        encoder.label = "GRAIL · static heightfield"
        encoder.setRenderPipelineState(renderPipeline)
        encoder.setCullMode(.back)
        encoder.setFrontFacing(.counterClockwise)
        encoder.setTriangleFillMode(wireframeEnabled ? .lines : .fill)
        encoder.setVertexBuffer(terrainBuffer, offset: 0, index: 0)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<FrameUniforms>.stride, index: 1)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<FrameUniforms>.stride, index: 1)

        encoder.setDepthStencilState(terrainDepthState)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: terrainVertexCount)

        encoder.setDepthStencilState(waterDepthState)
        encoder.drawPrimitives(type: .triangle, vertexStart: terrainVertexCount, vertexCount: 6)
        encoder.endEncoding()
        commandBuffer.present(drawable)
        commandBuffer.commit()

        fpsAccumulator += dt > 0 ? 1 / dt : 0
        fpsFrames += 1
        statsTimer += dt
        if statsTimer >= 0.35 {
            onStats?(Double(fpsAccumulator / Float(max(1, fpsFrames))), triangleCount)
            fpsAccumulator = 0
            fpsFrames = 0
            statsTimer = 0
        }
    }

    private func updateCamera(dt: Float) {
        yaw -= pendingLook.x * 0.0042
        pitch = min(0.5, max(-0.72, pitch - pendingLook.y * 0.0032))
        pendingLook = .zero
        let forward = SIMD3<Float>(sin(yaw), 0, -cos(yaw))
        let right = SIMD3<Float>(cos(yaw), 0, sin(yaw))
        cameraPosition += (forward * -movement.y + right * movement.x) * 19 * dt
        cameraPosition.y = min(52, max(3, cameraPosition.y))
    }

    // A compact, deterministic heightfield: quantized elevation creates the pixel-step relief;
    // duplicated cell vertices keep lighting faceted without normal maps or texture fetches.
    private static func makeWorld() -> ([TerrainVertex], Int, Int) {
        let cells = 192
        let size = cells + 1
        let step: Float = 1
        let start = -Float(cells) * step * 0.5
        var heights = [Float](repeating: 0, count: size * size)
        for z in 0..<size {
            for x in 0..<size {
                let worldX = start + Float(x) * step
                let worldZ = start + Float(z) * step
                heights[z * size + x] = heightAt(worldX, worldZ)
            }
        }

        var vertices: [TerrainVertex] = []
        vertices.reserveCapacity(cells * cells * 6 + 6)
        for z in 0..<cells {
            for x in 0..<cells {
                let x0 = start + Float(x) * step
                let z0 = start + Float(z) * step
                let x1 = x0 + step
                let z1 = z0 + step
                let p00 = SIMD3<Float>(x0, heights[z * size + x], z0)
                let p10 = SIMD3<Float>(x1, heights[z * size + x + 1], z0)
                let p01 = SIMD3<Float>(x0, heights[(z + 1) * size + x], z1)
                let p11 = SIMD3<Float>(x1, heights[(z + 1) * size + x + 1], z1)
                appendTriangle(p00, p01, p10, to: &vertices)
                appendTriangle(p10, p01, p11, to: &vertices)
            }
        }
        let terrainCount = vertices.count

        // Two oversized triangles form one cheap animated water surface at sea level.
        let extent: Float = 154
        let sea: Float = -1.1
        let a = SIMD3<Float>(-extent, sea, -extent)
        let b = SIMD3<Float>( extent, sea, -extent)
        let c = SIMD3<Float>( extent, sea,  extent)
        let d = SIMD3<Float>(-extent, sea,  extent)
        appendTriangle(a, d, b, material: 1, to: &vertices)
        appendTriangle(b, d, c, material: 1, to: &vertices)
        return (vertices, terrainCount, cells * cells * 2 + 2)
    }

    private static func appendTriangle(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>,
                                       material: Float = 0, to output: inout [TerrainVertex]) {
        let normal = simd_normalize(simd_cross(b - a, c - a))
        for point in [a, b, c] {
            output.append(TerrainVertex(positionMaterial: SIMD4(point.x, point.y, point.z, material),
                                        normal: SIMD4(normal.x, normal.y, normal.z, 0)))
        }
    }

    private static func heightAt(_ x: Float, _ z: Float) -> Float {
        let continental = fractalNoise(x * 0.012, z * 0.012, octaves: 4)
        let ridgeNoise = fractalNoise(x * 0.032 + 71.3, z * 0.032 - 29.1, octaves: 3)
        let detail = valueNoise(x * 0.11 - 12, z * 0.11 + 43)
        let ridge = pow(1 - abs(ridgeNoise * 2 - 1), 2.2) * 25
        let broad = (continental - 0.43) * 19
        let raw = -3.0 + broad + ridge + (detail - 0.5) * 2.2
        let radius = max(abs(x), abs(z)) / 96
        let edgeT = min(1, max(0, (1.11 - radius) / 0.34))
        let edge = edgeT * edgeT * (3 - 2 * edgeT)
        let islandHeight = -3.1 + (raw + 3.1) * edge
        let terrace: Float = 0.48
        return (islandHeight / terrace).rounded() * terrace
    }

    private static func fractalNoise(_ x: Float, _ z: Float, octaves: Int) -> Float {
        var amplitude: Float = 0.5
        var frequency: Float = 1
        var sum: Float = 0
        var normalizer: Float = 0
        for _ in 0..<octaves {
            sum += valueNoise(x * frequency, z * frequency) * amplitude
            normalizer += amplitude
            frequency *= 2
            amplitude *= 0.5
        }
        return sum / normalizer
    }

    private static func valueNoise(_ x: Float, _ z: Float) -> Float {
        let ix = Int(x.rounded(.down))
        let iz = Int(z.rounded(.down))
        let fx0 = x - Float(ix)
        let fz0 = z - Float(iz)
        let fx = fx0 * fx0 * (3 - 2 * fx0)
        let fz = fz0 * fz0 * (3 - 2 * fz0)
        let a = lattice(ix, iz)
        let b = lattice(ix + 1, iz)
        let c = lattice(ix, iz + 1)
        let d = lattice(ix + 1, iz + 1)
        let top = a + (b - a) * fx
        let bottom = c + (d - c) * fx
        return top + (bottom - top) * fz
    }

    private static func lattice(_ x: Int, _ z: Int) -> Float {
        var value = UInt32(truncatingIfNeeded: x &* 374_761_393 &+ z &* 668_265_263)
        value = (value ^ (value >> 13)) &* 1_274_126_177
        value ^= value >> 16
        return Float(value & 0x00FF_FFFF) / Float(0x0100_0000)
    }

    private static func perspective(aspect: Float) -> simd_float4x4 {
        let fov: Float = 62 * .pi / 180
        let y = 1 / tan(fov * 0.5)
        let x = y / max(0.1, aspect)
        let near: Float = 0.08
        let far: Float = 360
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
