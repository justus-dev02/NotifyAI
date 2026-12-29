// Setzt das Bild eines Mac-Fensters auf einen Hintergrund von 2880 × 1800, einer der Größen, die der
// Mac App Store annimmt. Aufruf durch scripts/screenshots.sh:
//
//   swift scripts/frame-mac-screenshot.swift fenster.png ziel.png

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("✗ \(message)\n".utf8))
    exit(1)
}

let arguments = CommandLine.arguments
guard arguments.count == 3 else { fail("Aufruf: frame-mac-screenshot.swift fenster.png ziel.png") }
let canvas = CGSize(width: 2_880, height: 1_800)
let space = CGColorSpace(name: CGColorSpace.sRGB)!

guard let source = CGImageSourceCreateWithURL(URL(filePath: arguments[1]) as CFURL, nil),
      let window = CGImageSourceCreateImageAtIndex(source, 0, nil),
      // Ohne Alphakanal: App Store Connect lehnt transparente Screenshots ab.
      let context = CGContext(data: nil, width: Int(canvas.width), height: Int(canvas.height), bitsPerComponent: 8,
                              bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
else { fail("\(arguments[1]) ist kein lesbares Bild.") }

let colors = [CGColor(srgbRed: 0.30, green: 0.45, blue: 0.78, alpha: 1), CGColor(srgbRed: 0.10, green: 0.14, blue: 0.26, alpha: 1)]
let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: [0, 1])!
context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: canvas.height), end: CGPoint(x: canvas.width, y: 0), options: [])

// Nie vergrößern, damit der Text scharf bleibt.
let scale = min(1, (canvas.width - 240) / CGFloat(window.width), (canvas.height - 200) / CGFloat(window.height))
let size = CGSize(width: (CGFloat(window.width) * scale).rounded(), height: (CGFloat(window.height) * scale).rounded())
let frame = CGRect(x: ((canvas.width - size.width) / 2).rounded(), y: ((canvas.height - size.height) / 2).rounded(),
                   width: size.width, height: size.height)
// Etwas größer als die Ecken des Fensters (26 pt bei 2×), damit nichts vom Schreibtisch durchscheint.
let radius = 56 * scale
let shape = CGPath(roundedRect: frame, cornerWidth: radius, cornerHeight: radius, transform: nil)

context.saveGState()
context.setShadow(offset: CGSize(width: 0, height: -24), blur: 80, color: CGColor(gray: 0, alpha: 0.45))
context.addPath(shape)
context.setFillColor(CGColor(gray: 0, alpha: 1))
context.fillPath()
context.restoreGState()

context.addPath(shape)
context.clip()
context.interpolationQuality = .high
context.draw(window, in: frame)

guard let image = context.makeImage(),
      let destination = CGImageDestinationCreateWithURL(URL(filePath: arguments[2]) as CFURL, UTType.png.identifier as CFString, 1, nil)
else { fail("Das Bild konnte nicht erzeugt werden.") }
CGImageDestinationAddImage(destination, image, nil)
guard CGImageDestinationFinalize(destination) else { fail("\(arguments[2]) konnte nicht geschrieben werden.") }
