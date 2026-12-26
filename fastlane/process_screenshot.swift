//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2026 Stanford University
//
// SPDX-License-Identifier: MIT
//

// Turns a picture taken by `simctl` into an image for the App Store or the README.
//
// Usage: swift process_screenshot.swift <screenshot.png> <output.png> [<device-frame.png>]
//
// Without a device frame, this only removes the alpha channel, since App Store Connect rejects images that have one.

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers


func loadImage(_ path: String) -> CGImage {
    guard let source = CGImageSourceCreateWithURL(URL(filePath: path) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
        fatalError("Unable to read \(path)")
    }
    return image
}


func makeContext(sizeOf image: CGImage, alpha: CGImageAlphaInfo) -> CGContext {
    guard let context = CGContext(
        data: nil,
        width: image.width,
        height: image.height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: image.colorSpace ?? CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: alpha.rawValue
    ) else {
        fatalError("Unable to create the bitmap")
    }
    context.interpolationQuality = .high
    return context
}


func makeOpaque(_ screenshot: CGImage) -> CGContext {
    let context = makeContext(sizeOf: screenshot, alpha: .noneSkipLast)
    context.draw(screenshot, in: CGRect(x: 0, y: 0, width: screenshot.width, height: screenshot.height))
    // The simulator draws a black square of 4 x 4 pixels in one of the corners; this covers all corners with the pixels next to them.
    let size = 6
    for isRight in [false, true] {
        for isBottom in [false, true] {
            let minX = isRight ? screenshot.width - size : 0
            let minY = isBottom ? screenshot.height - size : 0
            let neighbor = CGRect(x: isRight ? minX - size : minX + size, y: minY, width: size, height: size)
            if let patch = screenshot.cropping(to: neighbor) {
                // Unlike the image's, the context's origin is at the bottom.
                context.draw(patch, in: CGRect(x: minX, y: screenshot.height - size - minY, width: size, height: size))
            }
        }
    }
    return context
}


/// Places an iPhone Pro Max screenshot in the device frame the README uses.
func placeInFrame(_ screenshot: CGImage, frame: CGImage) -> CGContext {
    precondition(screenshot.width == 1320 && screenshot.height == 2868, "The frame only fits iPhone Pro Max screenshots.")
    let context = makeContext(sizeOf: frame, alpha: .premultipliedLast)
    // The part of the frame the screen takes up, which has the same margin above and below.
    // The frame is transparent there, except for the round corners and the Dynamic Island.
    let screen = CGRect(x: 180, y: 132, width: 2640, height: 5736)
    // Rounding the corners keeps them from sticking out of the frame; the frame itself then covers their exact shape.
    context.saveGState()
    context.addPath(CGPath(roundedRect: screen, cornerWidth: 340, cornerHeight: 340, transform: nil))
    context.clip()
    context.draw(screenshot, in: screen)
    context.restoreGState()
    context.draw(frame, in: CGRect(x: 0, y: 0, width: frame.width, height: frame.height))
    return context
}


let arguments = CommandLine.arguments
guard arguments.count == 3 || arguments.count == 4 else {
    fatalError("Usage: process_screenshot.swift <screenshot.png> <output.png> [<device-frame.png>]")
}
let screenshot = loadImage(arguments[1])
let context = arguments.count == 4 ? placeInFrame(screenshot, frame: loadImage(arguments[3])) : makeOpaque(screenshot)
let output = URL(filePath: arguments[2])
guard let image = context.makeImage(),
      let destination = CGImageDestinationCreateWithURL(output as CFURL, UTType.png.identifier as CFString, 1, nil) else {
    fatalError("Unable to create \(output.path)")
}
CGImageDestinationAddImage(destination, image, nil)
guard CGImageDestinationFinalize(destination) else {
    fatalError("Unable to write \(output.path)")
}
