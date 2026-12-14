import Foundation
import Metal

/// Offscreen pass on VisualWorker's serial queue. Read one immutable picture
/// back for every follower, independent of how many displays are visible.
final class GoomCube {
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let depthState: MTLDepthStencilState
    private var input: MTLTexture?
    private var color: MTLTexture?
    private var depth: MTLTexture?
    private var seconds: Float = 0

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue(),
              let library = try? device.makeLibrary(source: Self.shader, options: nil) else { return nil }
        let pass = MTLRenderPipelineDescriptor()
        pass.vertexFunction = library.makeFunction(name: "cubeVertex")
        pass.fragmentFunction = library.makeFunction(name: "cubeFragment")
        pass.colorAttachments[0].pixelFormat = .bgra8Unorm
        pass.depthAttachmentPixelFormat = .depth32Float
        let test = MTLDepthStencilDescriptor()
        test.depthCompareFunction = .less
        test.isDepthWriteEnabled = true
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: pass),
              let state = device.makeDepthStencilState(descriptor: test) else { return nil }
        self.queue = queue
        self.pipeline = pipeline
        self.depthState = state
    }

    private func allocate(_ w: Int, _ h: Int) {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm,
                                                         width: w, height: h, mipmapped: false)
        d.storageMode = .shared
        d.usage = .shaderRead
        input = queue.device.makeTexture(descriptor: d)
        d.usage = .renderTarget
        color = queue.device.makeTexture(descriptor: d)
        d.pixelFormat = .depth32Float
        d.storageMode = .private
        depth = queue.device.makeTexture(descriptor: d)
    }

    func draw(_ data: Data, width: Int, height: Int, elapsed: Int, distance: Double) -> Data? {
        guard data.count == 4 * width * height else { return nil }
        if input?.width != width || input?.height != height { allocate(width, height) }
        guard let input, let color, let depth, let buffer = queue.makeCommandBuffer() else { return nil }
        let region = MTLRegionMake2D(0, 0, width, height)
        data.withUnsafeBytes { input.replace(region: region, mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: width * 4) }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = color
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0.005, 0.008, 0.015, 1)
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.depthAttachment.texture = depth
        pass.depthAttachment.clearDepth = 1
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .dontCare
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        seconds += Float(elapsed) / 1000
        var uniforms = SIMD4<Float>(seconds, Float(distance), Float(width), Float(height))
        encoder.setRenderPipelineState(pipeline)
        encoder.setDepthStencilState(depthState)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout.size(ofValue: uniforms), index: 0)
        encoder.setFragmentTexture(input, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 36)
        encoder.endEncoding()
        buffer.commit()
        buffer.waitUntilCompleted()
        guard buffer.status == .completed else { return nil }
        var result = Data(count: data.count)
        result.withUnsafeMutableBytes { color.getBytes($0.baseAddress!, bytesPerRow: width * 4, from: region, mipmapLevel: 0) }
        return result
    }

    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;
    struct Vertex { float4 position [[position]]; float2 uv; float lighting; };
    vertex Vertex cubeVertex(uint id [[vertex_id]], constant float4 &u [[buffer(0)]]) {
        constexpr float2 corners[] = {{-1,-1},{1,-1},{1,1},{1,1},{-1,1},{-1,-1}};
        constexpr float3 normals[] = {{0,0,-1},{1,0,0},{0,0,1},{-1,0,0},{0,1,0},{0,-1,0}};
        float3 n = normals[id / 6];
        float3 x = abs(n.y) > 0.5 ? float3(1,0,0) : cross(n, float3(0,1,0));
        float2 corner = corners[id % 6];
        float3 p = n + corner.x * x + corner.y * cross(x, n);
        float a = u.x * 0.47 + 0.52, b = u.x * 0.31 + 0.33;
        float3x3 yaw(float3(cos(a),0,sin(a)), float3(0,1,0), float3(-sin(a),0,cos(a)));
        float3x3 pitch(float3(1,0,0), float3(0,cos(b),sin(b)), float3(0,-sin(b),cos(b)));
        p = pitch * yaw * p;
        n = pitch * yaw * n;
        float z = p.z + u.y;
        float2 aspect = min(u.z, u.w) / u.zw;
        Vertex v;
        v.position = float4(p.xy * 1.94 * aspect, z - 0.2, z);
        v.uv = 0.5 + 0.5 * float2(corner.x, -corner.y) * aspect;
        v.lighting = 0.62 + 0.38 * saturate(dot(n, normalize(float3(-0.2,0.5,-1))));
        return v;
    }
    fragment float4 cubeFragment(Vertex v [[stage_in]], texture2d<float> image [[texture(0)]]) {
        constexpr sampler s(coord::normalized, address::clamp_to_edge, filter::linear);
        return float4(image.sample(s, v.uv).rgb * v.lighting, 1);
    }
    """
}
