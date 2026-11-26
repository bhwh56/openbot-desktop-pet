import AppKit
import CoreGraphics
import CoreImage
import Foundation
import Vision

let args = CommandLine.arguments
guard args.count >= 4 else {
    fputs("Usage: cutout <input.png> <output.png> <preview.png> [icon.png]\n", stderr)
    exit(1)
}

let inputURL = URL(fileURLWithPath: args[1])
let outputURL = URL(fileURLWithPath: args[2])
let previewURL = URL(fileURLWithPath: args[3])
let iconURL = args.count >= 5 ? URL(fileURLWithPath: args[4]) : nil

guard let srcImg = NSImage(contentsOf: inputURL),
      let cgImage = srcImg.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    fputs("Failed to load input image\n", stderr)
    exit(1)
}

let width = cgImage.width
let height = cgImage.height
print("Loaded \(width)x\(height)")

// 1. Read original RGBA pixels (unpremultiplied-like via standard RGBA8)
let bytesPerPixel = 4
let bytesPerRow = width * bytesPerPixel
var srcPixels = [UInt8](repeating: 0, count: height * bytesPerRow)
let colorSpace = CGColorSpaceCreateDeviceRGB()
guard let srcCtx = CGContext(
    data: &srcPixels,
    width: width,
    height: height,
    bitsPerComponent: 8,
    bytesPerRow: bytesPerRow,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else {
    fputs("Failed to create source context\n", stderr)
    exit(1)
}
srcCtx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

// Sample background color from top corners
func pixelRGB(_ x: Int, _ y: Int) -> (Double, Double, Double) {
    let idx = (y * width + x) * 4
    return (Double(srcPixels[idx]), Double(srcPixels[idx + 1]), Double(srcPixels[idx + 2]))
}

var bgRs: [Double] = []
var bgGs: [Double] = []
var bgBs: [Double] = []
for y in 15..<55 {
    for x in 15..<55 {
        let (r, g, b) = pixelRGB(x, y)
        bgRs.append(r); bgGs.append(g); bgBs.append(b)
        let (r2, g2, b2) = pixelRGB(width - 1 - x, y)
        bgRs.append(r2); bgGs.append(g2); bgBs.append(b2)
    }
}
bgRs.sort(); bgGs.sort(); bgBs.sort()
let bgR = bgRs[bgRs.count / 2]
let bgG = bgGs[bgGs.count / 2]
let bgB = bgBs[bgBs.count / 2]
print(String(format: "Sampled background RGB: (%.1f, %.1f, %.1f)", bgR, bgG, bgB))

// 2. Run Apple Vision Foreground Instance Mask
let request = VNGenerateForegroundInstanceMaskRequest()
let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
try handler.perform([request])

guard let result = request.results?.first else {
    fputs("Vision returned no foreground mask\n", stderr)
    exit(1)
}

let maskPixelBuffer = try result.generateScaledMaskForImage(forInstances: result.allInstances, from: handler)
let ciMask = CIImage(cvPixelBuffer: maskPixelBuffer)
let ciContext = CIContext(options: [.useSoftwareRenderer: false])
guard let maskCG = ciContext.createCGImage(ciMask, from: CGRect(x: 0, y: 0, width: width, height: height)) else {
    fputs("Failed to rasterize Vision mask\n", stderr)
    exit(1)
}

var maskBytes = [UInt8](repeating: 0, count: width * height)
let graySpace = CGColorSpaceCreateDeviceGray()
guard let maskCtx = CGContext(
    data: &maskBytes,
    width: width,
    height: height,
    bitsPerComponent: 8,
    bytesPerRow: width,
    space: graySpace,
    bitmapInfo: CGImageAlphaInfo.none.rawValue
) else {
    fputs("Failed to create mask context\n", stderr)
    exit(1)
}
maskCtx.draw(maskCG, in: CGRect(x: 0, y: 0, width: width, height: height))

// 3. Detect & remove enclosed background holes (hair gaps, ribbon loops, arm gaps)
// Background is a very distinctive cool-gray-green (~182, 194, 188) where G > R and B >= R,
// whereas skin/hair/clothes/white bow are either warm (R >= G), very bright (>228), or dark (<120).
var alpha = [Float](repeating: 0, count: width * height)
for i in 0..<(width * height) {
    alpha[i] = Float(maskBytes[i]) / 255.0
}

func bgDistance(_ idx4: Int) -> Double {
    let r = Double(srcPixels[idx4])
    let g = Double(srcPixels[idx4 + 1])
    let b = Double(srcPixels[idx4 + 2])
    let dr = r - bgR
    let dg = g - bgG
    let db = b - bgB
    return sqrt(dr * dr + dg * dg + db * db)
}

func isStrictBgColor(_ idx4: Int) -> Bool {
    let r = Double(srcPixels[idx4])
    let g = Double(srcPixels[idx4 + 1])
    let dist = bgDistance(idx4)
    // Must match cool gray-green tone strictly (G > R + 2, not bright white, not warm skin/pink)
    return dist < 24.0 && (g - r) >= 2.0 && r < 215.0 && g < 222.0 && r > 145.0
}

// Find connected components of strict background-colored pixels that are currently opaque in mask
var visited = [Bool](repeating: false, count: width * height)
var holeMask = [Bool](repeating: false, count: width * height)
var holeCount = 0
var holePixelsTotal = 0

var queue = [Int]()
queue.reserveCapacity(65536)

for y in 0..<height {
    for x in 0..<width {
        let p = y * width + x
        if visited[p] || alpha[p] < 0.25 { continue }
        if !isStrictBgColor(p * 4) { continue }
        // BFS component
        queue.removeAll(keepingCapacity: true)
        var head = 0
        visited[p] = true
        queue.append(p)
        var touchesLowAlpha = false
        while head < queue.count {
            let cur = queue[head]
            head += 1
            let cx = cur % width
            let cy = cur / width
            let neighbors = [
                (cx - 1, cy), (cx + 1, cy), (cx, cy - 1), (cx, cy + 1)
            ]
            for (nx, ny) in neighbors {
                if nx < 0 || nx >= width || ny < 0 || ny >= height {
                    touchesLowAlpha = true
                    continue
                }
                let np = ny * width + nx
                if alpha[np] < 0.2 {
                    touchesLowAlpha = true
                }
                if !visited[np] && alpha[np] >= 0.25 && isStrictBgColor(np * 4) {
                    visited[np] = true
                    queue.append(np)
                }
            }
        }
        // Only treat as genuine background hole if large enough (>= 25 px) or touches exterior transparent mask
        if queue.count >= 25 || touchesLowAlpha {
            holeCount += 1
            holePixelsTotal += queue.count
            for idx in queue {
                holeMask[idx] = true
                alpha[idx] = 0.0
            }
        }
    }
}
print("Cleaned \(holeCount) background holes/fringes (\(holePixelsTotal) pixels)")

// Soft-feather 2px fringe immediately adjacent to cleaned holes if color leans toward background
var alphaCopy = alpha
for y in 1..<(height - 1) {
    for x in 1..<(width - 1) {
        let p = y * width + x
        if alphaCopy[p] <= 0.05 { continue }
        var nearHole = false
        for dy in -2...2 {
            let ny = y + dy
            if ny < 0 || ny >= height { continue }
            for dx in -2...2 {
                let nx = x + dx
                if nx < 0 || nx >= width { continue }
                if holeMask[ny * width + nx] {
                    nearHole = true
                    break
                }
            }
            if nearHole { break }
        }
        if nearHole {
            let dist = bgDistance(p * 4)
            let r = Double(srcPixels[p * 4])
            let g = Double(srcPixels[p * 4 + 1])
            if dist < 42.0 && g >= r - 2.0 {
                let t = max(0.0, min(1.0, (dist - 16.0) / 26.0))
                alpha[p] = min(alpha[p], Float(t))
            }
        }
    }
}

// 4. Decontaminate semi-transparent edge colors against background RGB & build final RGBA buffer
var outPixels = [UInt8](repeating: 0, count: height * bytesPerRow)
var minX = width, minY = height, maxX = 0, maxY = 0

for y in 0..<height {
    for x in 0..<width {
        let p = y * width + x
        let a = alpha[p]
        let idx = p * 4
        if a < 0.03 {
            outPixels[idx] = 0
            outPixels[idx + 1] = 0
            outPixels[idx + 2] = 0
            outPixels[idx + 3] = 0
            continue
        }
        var r = Double(srcPixels[idx])
        var g = Double(srcPixels[idx + 1])
        var b = Double(srcPixels[idx + 2])

        // Color decontamination for partial alpha edges (removes pale/gray-green halo on dark desktop)
        var outA = Double(a)
        if outA < 0.14 {
            outPixels[idx] = 0; outPixels[idx + 1] = 0; outPixels[idx + 2] = 0; outPixels[idx + 3] = 0
            continue
        }
        if outA < 0.96 {
            // Pull edge RGB toward nearest opaque interior pixel so dark desktops have zero bright fringe
            var sumR = 0.0, sumG = 0.0, sumB = 0.0, cnt = 0.0
            for dy in -2...2 {
                let ny = y + dy
                if ny < 0 || ny >= height { continue }
                for dx in -2...2 {
                    let nx = x + dx
                    if nx < 0 || nx >= width { continue }
                    let np = ny * width + nx
                    if alpha[np] >= 0.95 {
                        sumR += Double(srcPixels[np * 4])
                        sumG += Double(srcPixels[np * 4 + 1])
                        sumB += Double(srcPixels[np * 4 + 2])
                        cnt += 1.0
                    }
                }
            }
            if cnt > 0 {
                r = sumR / cnt
                g = sumG / cnt
                b = sumB / cnt
            } else {
                let invA = 1.0 / max(outA, 0.25)
                r = max(0, min(255, (r - (1.0 - outA) * bgR) * invA))
                g = max(0, min(255, (g - (1.0 - outA) * bgG) * invA))
                b = max(0, min(255, (b - (1.0 - outA) * bgB) * invA))
            }
            // Gently tighten faint outer rim alpha
            outA = max(0.0, min(1.0, (outA - 0.14) / 0.86))
        }

        // Soft bottom fade over bottom 150px (~15pt at display size) so waist-up crop floats gracefully
        let bottomDist = height - 1 - y
        if bottomDist < 150 {
            let t = max(0.0, Double(bottomDist - 12) / 138.0)
            let smooth = t * t * (3.0 - 2.0 * t)
            outA *= smooth
        }

        // Premultiply for CGContext premultipliedLast
        let af = outA
        outPixels[idx] = UInt8(max(0, min(255, round(r * af))))
        outPixels[idx + 1] = UInt8(max(0, min(255, round(g * af))))
        outPixels[idx + 2] = UInt8(max(0, min(255, round(b * af))))
        outPixels[idx + 3] = UInt8(max(0, min(255, round(af * 255.0))))

        if a > 0.15 {
            if x < minX { minX = x }
            if x > maxX { maxX = x }
            if y < minY { minY = y }
            if y > maxY { maxY = y }
        }
    }
}

print("Foreground bounds: x=[\(minX)..\(maxX)] y=[\(minY)..\(maxY)]")

guard let outCtx = CGContext(
    data: &outPixels,
    width: width,
    height: height,
    bitsPerComponent: 8,
    bytesPerRow: bytesPerRow,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
), let fullCutCG = outCtx.makeImage() else {
    fputs("Failed to build output CGImage\n", stderr)
    exit(1)
}

// Crop tightly with small padding (keep bottom flush if touching bottom, small padding on top/sides)
let padX = 24
let padTop = 24
let padBottom = 12
let cropX = max(0, minX - padX)
let cropY = max(0, minY - padTop)
let cropW = min(width - cropX, (maxX - minX + 1) + padX * 2)
let cropH = min(height - cropY, (maxY - minY + 1) + padTop + padBottom)
let cropRect = CGRect(x: cropX, y: cropY, width: cropW, height: cropH)

guard let croppedCG = fullCutCG.cropping(to: cropRect) else {
    fputs("Failed to crop\n", stderr)
    exit(1)
}

// Resize cleanly to 768px max dimension for Retina desktop pet asset
let maxDim: CGFloat = 768
let scale = min(maxDim / CGFloat(cropW), maxDim / CGFloat(cropH))
let targetW = Int(round(CGFloat(cropW) * scale))
let targetH = Int(round(CGFloat(cropH) * scale))

func savePNG(_ cg: CGImage, to url: URL) throws {
    let rep = NSBitmapImageRep(cgImage: cg)
    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "cutout", code: 2)
    }
    try data.write(to: url)
}

guard let resizeCtx = CGContext(
    data: nil,
    width: targetW,
    height: targetH,
    bitsPerComponent: 8,
    bytesPerRow: 0,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else {
    fputs("Failed to create resize context\n", stderr)
    exit(1)
}
resizeCtx.interpolationQuality = .high
resizeCtx.draw(croppedCG, in: CGRect(x: 0, y: 0, width: targetW, height: targetH))
guard let finalCG = resizeCtx.makeImage() else {
    fputs("Failed to make resized image\n", stderr)
    exit(1)
}
try savePNG(finalCG, to: outputURL)
print("Saved cutout \(targetW)x\(targetH) -> \(outputURL.path)")

// 5. Generate split dark/light checkerboard verification preview
let pvW = targetW * 2
let pvH = targetH
guard let pvCtx = CGContext(
    data: nil,
    width: pvW,
    height: pvH,
    bitsPerComponent: 8,
    bytesPerRow: 0,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else {
    exit(1)
}
// Left half: dark macOS desktop backdrop
pvCtx.setFillColor(CGColor(red: 0.11, green: 0.11, blue: 0.14, alpha: 1))
pvCtx.fill(CGRect(x: 0, y: 0, width: targetW, height: targetH))
// Right half: light warm backdrop
pvCtx.setFillColor(CGColor(red: 0.94, green: 0.95, blue: 0.97, alpha: 1))
pvCtx.fill(CGRect(x: targetW, y: 0, width: targetW, height: targetH))
pvCtx.draw(finalCG, in: CGRect(x: 0, y: 0, width: targetW, height: targetH))
pvCtx.draw(finalCG, in: CGRect(x: targetW, y: 0, width: targetW, height: targetH))
if let pvCG = pvCtx.makeImage() {
    try savePNG(pvCG, to: previewURL)
    print("Saved preview -> \(previewURL.path)")
}

// 6. Generate circular headshot icon for menu bar / app icon (256x256)
if let iconURL = iconURL {
    let iconSize = 256
    if let iCtx = CGContext(
        data: nil,
        width: iconSize,
        height: iconSize,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) {
        iCtx.interpolationQuality = .high
        let outerCircle = CGRect(x: 6, y: 6, width: iconSize - 12, height: iconSize - 12)
        let innerCircle = outerCircle.insetBy(dx: 5, dy: 5)
        // 1. Fill circular backdrop inside innerCircle
        iCtx.saveGState()
        iCtx.addEllipse(in: innerCircle)
        iCtx.clip()
        iCtx.setFillColor(CGColor(red: 0.14, green: 0.10, blue: 0.15, alpha: 1))
        iCtx.fill(CGRect(x: 0, y: 0, width: iconSize, height: iconSize))
        // 2. Draw Inori portrait strictly inside innerCircle so pigtails/sleeves never bleed onto border
        let headRect = CGRect(
            x: Int(Double(width) * 0.13),
            y: 0,
            width: Int(Double(width) * 0.74),
            height: Int(Double(height) * 0.74)
        )
        if let headCG = fullCutCG.cropping(to: headRect) {
            iCtx.draw(headCG, in: CGRect(x: 18, y: 8, width: iconSize - 36, height: iconSize - 36))
        }
        iCtx.restoreGState()
        // 3. Draw opaque delicate pink ring cleanly ON TOP of the clipped portrait edge
        iCtx.setStrokeColor(CGColor(red: 1.0, green: 0.58, blue: 0.71, alpha: 1.0))
        iCtx.setLineWidth(7)
        iCtx.strokeEllipse(in: outerCircle.insetBy(dx: 3.5, dy: 3.5))
        if let iCG = iCtx.makeImage() {
            try savePNG(iCG, to: iconURL)
            print("Saved icon -> \(iconURL.path)")
        }
    }
}
