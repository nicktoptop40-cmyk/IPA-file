import MetalKit
import SceneKit

/// Desenha a cena em tela cheia ou em duas imagens, uma por olho, com correção de lente.
///
/// O RealityKit do iOS 17 não desenha a mesma cena por duas câmeras em texturas próprias.
/// Por isso o modo estereoscópico usa SCNRenderer e Metal.
final class VRMetalView: MTKView {
    private struct EyeTarget {
        var color: MTLTexture
        var multisample: MTLTexture?
        var depth: MTLTexture
    }

    /// `hands` desenha só os controles, com fundo transparente, sobre as janelas de apps.
    enum Role {
        case scene, hands
    }

    var session: ExperienceSession?
    /// Chamado depois de atualizar a cena e antes de desenhar.
    var onStep: (() -> Void)?
    private let role: Role
    var renderScale = 0.8 { didSet { if renderScale != oldValue { eyeTargets = [:] } } }
    var samples = 4 { didSet { if samples != oldValue { eyeTargets = [:] } } }

    private let commandQueue: MTLCommandQueue?
    private let sceneRenderer: SCNRenderer
    private var lensPipeline: MTLRenderPipelineState?
    private var streamPipeline: MTLRenderPipelineState?
    private var passthroughPipeline: MTLRenderPipelineState?
    private var textureCache: CVMetalTextureCache?
    private var eyeTargets: [Eye: EyeTarget] = [:]
    private var lastTime = CACurrentMediaTime()

    init(device: MTLDevice?, role: Role = .scene) {
        self.role = role
        commandQueue = device?.makeCommandQueue()
        sceneRenderer = SCNRenderer(device: device, options: nil)
        super.init(frame: .zero, device: device)
        colorPixelFormat = .bgra8Unorm_srgb
        depthStencilPixelFormat = .invalid
        framebufferOnly = true
        isOpaque = role == .scene
        backgroundColor = role == .scene ? .black : .clear
        clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: role == .scene ? 1 : 0)
        sceneRenderer.autoenablesDefaultLighting = false
        lensPipeline = makePipeline("lens_fragment")
        streamPipeline = makePipeline("stream_fragment")
        passthroughPipeline = makePipeline("passthrough_fragment")
        if let device { CVMetalTextureCacheCreate(nil, nil, device, nil, &textureCache) }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("Use init(device:)")
    }

    private func makePipeline(_ fragment: String) -> MTLRenderPipelineState? {
        guard let device, let library = device.makeDefaultLibrary() else { return nil }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "lens_vertex")
        descriptor.fragmentFunction = library.makeFunction(name: fragment)
        descriptor.colorAttachments[0].pixelFormat = colorPixelFormat
        return try? device.makeRenderPipelineState(descriptor: descriptor)
    }

    override func draw(_ rect: CGRect) {
        let now = CACurrentMediaTime()
        let elapsed = Float(min(now - lastTime, 0.1))
        lastTime = now
        guard let session, drawableSize.width > 0, drawableSize.height > 0 else { return }
        if role == .scene {
            session.viewAspect = Float(drawableSize.width / drawableSize.height)
            session.step(elapsed: elapsed, interface: window?.windowScene?.interfaceOrientation ?? .landscapeRight)
            onStep?()
            // O jogo web cobre tudo: desenhar a cena embaixo só gastaria bateria.
            if session.experience is WebGameExperience, session.experience.coversScene { return }
        }

        guard let buffer = commandQueue?.makeCommandBuffer(), let lensPipeline else { return }
        let isStereo = session.isStereo
        let eyes: [Eye] = isStereo ? [.left, .right] : [.left]
        let eyeWidth = drawableSize.width / CGFloat(eyes.count)
        let size = CGSize(width: eyeWidth, height: drawableSize.height)
        let rig = role == .scene ? session.experience.rig : session.handRig
        let scene = role == .scene ? session.experience.scene : session.handScene
        if sceneRenderer.scene !== scene { sceneRenderer.scene = scene }

        // Com a imagem do PC, a cena do app não é desenhada.
        let stream = role == .scene ? (session.experience as? PCExperience)?.frame : nil
        // No modo Mundo real a câmera entra atrás da cena, que é desenhada sem fundo.
        let isPassthrough = role == .scene && session.experience.stage?.isPassthrough == true
        let real = isPassthrough ? session.context.services.hands.passthrough : nil
        let planes = (stream?.image ?? real?.image.buffer).map { streamPlanes($0) } ?? []
        let showsStream = stream != nil && planes.count == 2 && streamPipeline != nil
        let showsReal = real != nil && planes.count == 2 && passthroughPipeline != nil

        for eye in eyes where !showsStream {
            guard let target = target(for: eye, size: size) else { return }
            sceneRenderer.pointOfView = !isStereo ? rig.centerCamera : (eye == .left ? rig.leftCamera : rig.rightCamera)
            sceneRenderer.render(
                atTime: now,
                viewport: CGRect(x: 0, y: 0, width: target.color.width, height: target.color.height),
                commandBuffer: buffer, passDescriptor: pass(for: target, isClear: isPassthrough)
            )
        }

        guard let output = currentRenderPassDescriptor, let drawable = currentDrawable,
              let encoder = buffer.makeRenderCommandEncoder(descriptor: output) else {
            buffer.commit()
            return
        }
        let special = showsStream ? streamPipeline : (showsReal ? passthroughPipeline : nil)
        encoder.setRenderPipelineState(special ?? lensPipeline)
        let lens = session.context.store.settings.lens
        for (index, eye) in eyes.enumerated() {
            var uniforms = LensUniforms()
            if isStereo {
                uniforms = LensGeometry.uniforms(
                    for: eye, settings: lens, screenWidth: Double(max(bounds.width, bounds.height)),
                    aspect: Double(size.width / size.height)
                )
            }
            encoder.setViewport(MTLViewport(
                originX: Double(CGFloat(index) * eyeWidth), originY: 0,
                width: Double(eyeWidth), height: Double(size.height), znear: 0, zfar: 1
            ))
            let vertical = Float(tan((isStereo ? lens.fieldOfView : ExperienceSession.monoFieldOfView) * .pi / 360))
            let view = SIMD2(vertical * Float(size.width / size.height), vertical)
            if showsReal, let real {
                var realUniforms = StreamUniforms.passthrough(
                    now: rig.head.simdOrientation, captured: real.head.orientation,
                    interface: window?.windowScene?.interfaceOrientation ?? .landscapeRight,
                    view: view, frame: real.image.halfTangent
                )
                for (plane, texture) in planes.enumerated() {
                    encoder.setFragmentTexture(CVMetalTextureGetTexture(texture), index: plane)
                }
                encoder.setFragmentTexture(eyeTargets[eye]?.color, index: 2)
                encoder.setFragmentBytes(&realUniforms, length: MemoryLayout<StreamUniforms>.stride, index: 1)
            } else if showsStream, let stream {
                var streamUniforms = StreamUniforms(
                    turn: simd_float3x3(stream.orientation.inverse * rig.head.simdOrientation),
                    view: view,
                    frame: stream.tangent, side: eye == .left ? 0 : 1
                )
                for (plane, texture) in planes.enumerated() {
                    encoder.setFragmentTexture(CVMetalTextureGetTexture(texture), index: plane)
                }
                encoder.setFragmentBytes(&streamUniforms, length: MemoryLayout<StreamUniforms>.stride, index: 1)
            } else {
                encoder.setFragmentTexture(eyeTargets[eye]?.color, index: 0)
            }
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<LensUniforms>.stride, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
        encoder.endEncoding()
        // As texturas do vídeo precisam existir até a placa terminar.
        if special != nil { buffer.addCompletedHandler { _ in withExtendedLifetime(planes) {} } }
        if presentsWithTransaction {
            // Cena e janelas do Core Animation aparecem no mesmo quadro.
            buffer.commit()
            buffer.waitUntilScheduled()
            drawable.present()
        } else {
            buffer.present(drawable)
            buffer.commit()
        }
    }

    /// Planos de brilho e de cor do vídeo, sem copiar a imagem.
    private func streamPlanes(_ image: CVPixelBuffer) -> [CVMetalTexture] {
        guard let textureCache, CVPixelBufferGetPlaneCount(image) == 2 else { return [] }
        return [MTLPixelFormat.r8Unorm, .rg8Unorm].enumerated().compactMap { plane, format in
            var texture: CVMetalTexture?
            CVMetalTextureCacheCreateTextureFromImage(
                nil, textureCache, image, nil, format, CVPixelBufferGetWidthOfPlane(image, plane),
                CVPixelBufferGetHeightOfPlane(image, plane), plane, &texture
            )
            return texture
        }
    }

    private func pass(for target: EyeTarget, isClear: Bool) -> MTLRenderPassDescriptor {
        let pass = MTLRenderPassDescriptor()
        if let multisample = target.multisample {
            pass.colorAttachments[0].texture = multisample
            pass.colorAttachments[0].resolveTexture = target.color
            pass.colorAttachments[0].storeAction = .multisampleResolve
        } else {
            pass.colorAttachments[0].texture = target.color
            pass.colorAttachments[0].storeAction = .store
        }
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = isClear ? MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0) : clearColor
        pass.depthAttachment.texture = target.depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .dontCare
        pass.depthAttachment.clearDepth = 1
        return pass
    }

    private func target(for eye: Eye, size: CGSize) -> EyeTarget? {
        let width = max(Int(size.width * renderScale), 1)
        let height = max(Int(size.height * renderScale), 1)
        if let existing = eyeTargets[eye], existing.color.width == width, existing.color.height == height {
            return existing
        }
        guard let device else { return nil }
        let count = device.supportsTextureSampleCount(samples) ? samples : 1

        func texture(_ format: MTLPixelFormat, samples: Int, isSampled: Bool) -> MTLTexture? {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: format, width: width, height: height, mipmapped: false
            )
            descriptor.storageMode = .private
            descriptor.usage = isSampled ? [.renderTarget, .shaderRead] : .renderTarget
            if samples > 1 {
                descriptor.textureType = .type2DMultisample
                descriptor.sampleCount = samples
            }
            return device.makeTexture(descriptor: descriptor)
        }

        guard let color = texture(colorPixelFormat, samples: 1, isSampled: true),
              let depth = texture(.depth32Float, samples: count, isSampled: false) else { return nil }
        let multisample = count > 1 ? texture(colorPixelFormat, samples: count, isSampled: false) : nil
        let target = EyeTarget(color: color, multisample: multisample, depth: depth)
        eyeTargets[eye] = target
        return target
    }
}
