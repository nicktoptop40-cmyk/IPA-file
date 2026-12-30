import ARKit
import CoreMotion
import Metal
import UIKit

/// O que este aparelho suporta, consultado nas APIs do sistema. Suportar não significa estar ativo.
struct DeviceCapabilities: Equatable {
    var supports3DOF: Bool
    var supports6DOF: Bool
    var gpuName: String?
    var maximumFPS: Int
    var memoryGB: Double

    @MainActor
    static func detect() -> DeviceCapabilities {
        DeviceCapabilities(
            supports3DOF: CMMotionManager().isDeviceMotionAvailable,
            supports6DOF: ARWorldTrackingConfiguration.isSupported,
            gpuName: MTLCreateSystemDefaultDevice()?.name,
            maximumFPS: UIScreen.main.maximumFramesPerSecond,
            memoryGB: Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824
        )
    }
}
