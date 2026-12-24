import MonitorsCore
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreVideo
import Foundation
import Metal
import QuartzCore

struct StreamFilterSettings: Sendable, Equatable {
    var brightness: Double = 0.0    // -0.5 ... 0.5
    var contrast: Double = 1.0      // 0.5 ... 1.8
    var saturation: Double = 1.0    // 0.0 ... 2.0
    var sharpness: Double = 0.0     // 0.0 ... 2.0
}

/// Real-time GPU CoreImage / Metal processor for PiP & streamed content.
final class VideoFilterProcessor: @unchecked Sendable {
    let device: MTLDevice?
    private let commandQueue: MTLCommandQueue?
    private let ciContext: CIContext
    private let colorSpace = CGColorSpaceCreateDeviceRGB()

    private var activeLUT: ParsedLUT?
    private var settings = StreamFilterSettings()

    init() {
        let mtlDevice = MTLCreateSystemDefaultDevice()
        self.device = mtlDevice
        self.commandQueue = mtlDevice?.makeCommandQueue()
        if let mtlDevice {
            self.ciContext = CIContext(mtlDevice: mtlDevice, options: [.cacheIntermediates: false])
        } else {
            self.ciContext = CIContext(options: [.useSoftwareRenderer: false])
        }
    }

    func updateSettings(_ newSettings: StreamFilterSettings) {
        self.settings = newSettings
    }

    func setLUT(_ lut: ParsedLUT?) {
        self.activeLUT = lut
    }

    func render(pixelBuffer: CVPixelBuffer, into layer: CAMetalLayer) {
        guard let commandQueue,
              let drawable = layer.nextDrawable(),
              let commandBuffer = commandQueue.makeCommandBuffer() else {
            return
        }

        var image = CIImage(cvPixelBuffer: pixelBuffer)
        image = applyFilters(to: image)

        let drawableSize = layer.drawableSize
        guard drawableSize.width > 0, drawableSize.height > 0 else { return }

        let scaleX = drawableSize.width / image.extent.width
        let scaleY = drawableSize.height / image.extent.height
        let scale = min(scaleX, scaleY)
        let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let offsetX = (drawableSize.width - scaled.extent.width) / 2.0
        let offsetY = (drawableSize.height - scaled.extent.height) / 2.0
        let centered = scaled.transformed(by: CGAffineTransform(translationX: offsetX, y: offsetY))

        let destination = CIRenderDestination(
            width: Int(drawableSize.width),
            height: Int(drawableSize.height),
            pixelFormat: layer.pixelFormat,
            commandBuffer: commandBuffer,
            mtlTextureProvider: { drawable.texture }
        )

        do {
            try ciContext.startTask(toClear: destination)
            try ciContext.startTask(toRender: centered, to: destination)
        } catch {
            return
        }

        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    private func applyFilters(to input: CIImage) -> CIImage {
        var current = input

        if abs(settings.brightness) > 0.001 ||
            abs(settings.contrast - 1.0) > 0.001 ||
            abs(settings.saturation - 1.0) > 0.001 {
            let controls = CIFilter.colorControls()
            controls.inputImage = current
            controls.brightness = Float(settings.brightness)
            controls.contrast = Float(settings.contrast)
            controls.saturation = Float(settings.saturation)
            if let out = controls.outputImage {
                current = out
            }
        }

        if settings.sharpness > 0.01 {
            let sharpen = CIFilter.sharpenLuminance()
            sharpen.inputImage = current
            sharpen.sharpness = Float(settings.sharpness)
            if let out = sharpen.outputImage {
                current = out
            }
        }

        if let lut = activeLUT {
            let cube = CIFilter.colorCubeWithColorSpace()
            cube.inputImage = current
            cube.cubeDimension = Float(lut.dimension)
            cube.cubeData = lut.cubeData
            cube.colorSpace = colorSpace
            if let out = cube.outputImage {
                current = out
            }
        }

        return current
    }
}
