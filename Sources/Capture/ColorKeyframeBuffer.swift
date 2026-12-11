#if canImport(ARKit) && os(iOS)
import Foundation
import ARKit
import simd

struct ColorKeyframe {
    let cameraToWorldInverse: matrix_float4x4
    let cameraWorldPosition: SIMD3<Float>
    let fx: Float
    let fy: Float
    let cx: Float
    let cy: Float
    let origWidth: Float
    let origHeight: Float
    let thumbWidth: Int
    let thumbHeight: Int
    let rgbBytes: [UInt8] // thumbWidth * thumbHeight * 3
    let depthWidth: Int
    let depthHeight: Int
    let depthGrid: [Float]
}

final class ColorKeyframeBuffer {
    private let lock = NSLock()
    private var keyframes: [ColorKeyframe] = []
    private var lastPosition: SIMD3<Float>?
    private var lastForward: SIMD3<Float>?
    private var lastTimestamp: TimeInterval = 0

    private let maxKeyframes = 60
    private let thumbWidth = 240
    private let thumbHeight = 180
    private let depthGridWidth = 64
    private let depthGridHeight = 48

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return keyframes.count
    }

    func reset() {
        lock.lock()
        keyframes.removeAll()
        lastPosition = nil
        lastForward = nil
        lastTimestamp = 0
        lock.unlock()
    }

    func snapshot() -> [ColorKeyframe] {
        lock.lock()
        defer { lock.unlock() }
        return keyframes
    }

    @discardableResult
    func capture(from frame: ARFrame) -> Bool {
        let camTransform = frame.camera.transform
        let col3 = camTransform.columns.3
        let pos = SIMD3<Float>(col3.x, col3.y, col3.z)
        let col2 = camTransform.columns.2
        let forward = simd_normalize(SIMD3<Float>(-col2.x, -col2.y, -col2.z))

        lock.lock()
        let currentCount = keyframes.count
        let shouldCapture: Bool
        if currentCount >= maxKeyframes {
            shouldCapture = false
        } else if let prevPos = lastPosition, let prevFwd = lastForward {
            let moved = simd_distance(pos, prevPos) > 0.15
            let cosAngle = min(max(simd_dot(forward, prevFwd), -1.0), 1.0)
            let rotated = acos(cosAngle) > 0.21 // ~12 degrees
            let timedOut = (frame.timestamp - lastTimestamp) > 0.65
            shouldCapture = moved || rotated || timedOut
        } else {
            shouldCapture = true
        }
        lock.unlock()

        guard shouldCapture else { return false }
        guard let kf = Self.extractKeyframe(
            from: frame,
            camPosition: pos,
            thumbW: thumbWidth,
            thumbH: thumbHeight,
            depthW: depthGridWidth,
            depthH: depthGridHeight
        ) else {
            return false
        }

        lock.lock()
        if keyframes.count < maxKeyframes {
            keyframes.append(kf)
            lastPosition = pos
            lastForward = forward
            lastTimestamp = frame.timestamp
        }
        lock.unlock()
        return true
    }

    static func sampleColor(
        in keyframes: [ColorKeyframe],
        worldPos: SIMD3<Float>,
        worldNormal: SIMD3<Float>
    ) -> SIMD3<Float>? {
        guard !keyframes.isEmpty else { return nil }

        var bestScore: Float = -Float.greatestFiniteMagnitude
        var bestColor: SIMD3<Float>?

        for kf in keyframes {
            let camPos = kf.cameraToWorldInverse * SIMD4<Float>(worldPos, 1.0)
            let depth = -camPos.z
            guard depth > 0.12 && depth < 8.0 else { continue }

            let u = kf.fx * (camPos.x / depth) + kf.cx
            let v = kf.fy * (-camPos.y / depth) + kf.cy
            let nx = u / kf.origWidth
            let ny = v / kf.origHeight
            guard nx >= 0.02 && nx < 0.98 && ny >= 0.02 && ny < 0.98 else { continue }

            // Check depth consistency to prevent projecting foreground color onto occluded walls
            if !kf.depthGrid.isEmpty {
                let dx = min(max(Int(nx * Float(kf.depthWidth)), 0), kf.depthWidth - 1)
                let dy = min(max(Int(ny * Float(kf.depthHeight)), 0), kf.depthHeight - 1)
                let measuredDepth = kf.depthGrid[dy * kf.depthWidth + dx]
                if measuredDepth > 0.05 && abs(measuredDepth - depth) > 0.30 {
                    continue
                }
            }

            let toCam = simd_normalize(kf.cameraWorldPosition - worldPos)
            let facing = simd_dot(worldNormal, toCam)
            let weight = (facing > 0.05 ? facing : 0.05) / max(depth, 0.25)

            // Slight preference for centered pixels
            let centerDist = abs(nx - 0.5) + abs(ny - 0.5)
            let score = weight * (1.0 - 0.35 * centerDist)

            if score > bestScore {
                let tx = min(max(Int(nx * Float(kf.thumbWidth)), 0), kf.thumbWidth - 1)
                let ty = min(max(Int(ny * Float(kf.thumbHeight)), 0), kf.thumbHeight - 1)
                let idx = (ty * kf.thumbWidth + tx) * 3
                let r = Float(kf.rgbBytes[idx]) / 255.0
                let g = Float(kf.rgbBytes[idx + 1]) / 255.0
                let b = Float(kf.rgbBytes[idx + 2]) / 255.0
                bestScore = score
                bestColor = SIMD3<Float>(r, g, b)
            }
        }

        return bestColor
    }

    private static func extractKeyframe(
        from frame: ARFrame,
        camPosition: SIMD3<Float>,
        thumbW: Int,
        thumbH: Int,
        depthW: Int,
        depthH: Int
    ) -> ColorKeyframe? {
        let pb = frame.capturedImage
        guard CVPixelBufferGetPlaneCount(pb) >= 2 else { return nil }
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }

        guard let yBase = CVPixelBufferGetBaseAddressOfPlane(pb, 0),
              let uvBase = CVPixelBufferGetBaseAddressOfPlane(pb, 1) else {
            return nil
        }

        let origW = CVPixelBufferGetWidth(pb)
        let origH = CVPixelBufferGetHeight(pb)
        let yPtr = UnsafePointer(yBase.assumingMemoryBound(to: UInt8.self))
        let yBPR = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
        let uvPtr = UnsafePointer(uvBase.assumingMemoryBound(to: UInt8.self))
        let uvBPR = CVPixelBufferGetBytesPerRowOfPlane(pb, 1)

        var rgb = [UInt8](repeating: 0, count: thumbW * thumbH * 3)
        for ty in 0..<thumbH {
            let sy = min((ty * origH) / thumbH, origH - 1)
            for tx in 0..<thumbW {
                let sx = min((tx * origW) / thumbW, origW - 1)
                let yVal = Float(yPtr[sy * yBPR + sx]) / 255.0
                let uvIdx = (sy / 2) * uvBPR + (sx / 2) * 2
                let cb = Float(uvPtr[uvIdx]) / 255.0 - 0.5
                let cr = Float(uvPtr[uvIdx + 1]) / 255.0 - 0.5

                let r = min(max(yVal + 1.402 * cr, 0), 1)
                let g = min(max(yVal - 0.344136 * cb - 0.714136 * cr, 0), 1)
                let b = min(max(yVal + 1.772 * cb, 0), 1)

                let outIdx = (ty * thumbW + tx) * 3
                rgb[outIdx] = UInt8(r * 255.0)
                rgb[outIdx + 1] = UInt8(g * 255.0)
                rgb[outIdx + 2] = UInt8(b * 255.0)
            }
        }

        var depthGrid: [Float] = []
        if let sceneDepth = frame.sceneDepth {
            let dp = sceneDepth.depthMap
            CVPixelBufferLockBaseAddress(dp, .readOnly)
            if let dBase = CVPixelBufferGetBaseAddress(dp) {
                let dw = CVPixelBufferGetWidth(dp)
                let dh = CVPixelBufferGetHeight(dp)
                let dbpr = CVPixelBufferGetBytesPerRow(dp)
                depthGrid = [Float](repeating: 0, count: depthW * depthH)
                for dy in 0..<depthH {
                    let sy = min((dy * dh) / depthH, dh - 1)
                    for dx in 0..<depthW {
                        let sx = min((dx * dw) / depthW, dw - 1)
                        let d = dBase.advanced(by: sy * dbpr + sx * MemoryLayout<Float32>.stride)
                            .loadUnaligned(fromByteOffset: 0, as: Float32.self)
                        depthGrid[dy * depthW + dx] = d.isFinite ? Float(d) : 0
                    }
                }
            }
            CVPixelBufferUnlockBaseAddress(dp, .readOnly)
        }

        let intr = frame.camera.intrinsics
        return ColorKeyframe(
            cameraToWorldInverse: simd_inverse(frame.camera.transform),
            cameraWorldPosition: camPosition,
            fx: intr[0][0],
            fy: intr[1][1],
            cx: intr[2][0],
            cy: intr[2][1],
            origWidth: Float(origW),
            origHeight: Float(origH),
            thumbWidth: thumbW,
            thumbHeight: thumbH,
            rgbBytes: rgb,
            depthWidth: depthW,
            depthHeight: depthH,
            depthGrid: depthGrid
        )
    }
}
#endif
