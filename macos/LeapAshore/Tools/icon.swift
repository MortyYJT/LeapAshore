// LeapAshore rail mark, matching web/app/icon.svg, rendered at each native icon size.
import AppKit

let directory = URL(fileURLWithPath:CommandLine.arguments[1])
try FileManager.default.createDirectory(at:directory, withIntermediateDirectories:true)
for base in [16,32,128,256,512] {
    for scale in [1,2] {
        let n = base * scale
        let pixels = NSBitmapImageRep(bitmapDataPlanes:nil, pixelsWide:n, pixelsHigh:n,
            bitsPerSample:8, samplesPerPixel:4, hasAlpha:true, isPlanar:false,
            colorSpaceName:.deviceRGB, bytesPerRow:0,bitsPerPixel:0)!
        let context = NSGraphicsContext(bitmapImageRep:pixels)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        let c = context.cgContext
        c.scaleBy(x:CGFloat(n)/1024,y:CGFloat(n)/1024)
        c.translateBy(x:0,y:1024)
        c.scaleBy(x:1,y:-1)
        let body = CGPath(roundedRect:CGRect(x:88,y:88,width:848,height:848),cornerWidth:195,cornerHeight:195,transform:nil)
        c.setFillColor(NSColor(srgbRed:0.105,green:0.12,blue:0.145,alpha:1).cgColor)
        c.addPath(body)
        c.fillPath()
        c.translateBy(x:512,y:512)
        c.scaleBy(x:25,y:25)
        c.translateBy(x:-14.25,y:-15.6)
        c.setLineCap(.round)
        c.setLineWidth(2.85)
        c.setStrokeColor(NSColor.white.cgColor)
        c.move(to:CGPoint(x:3.5,y:22))
        c.addCurve(to:CGPoint(x:19.5,y:12.8),control1:CGPoint(x:4,y:10.5),control2:CGPoint(x:13,y:5))
        c.move(to:CGPoint(x:11,y:22.5))
        c.addLine(to:CGPoint(x:25,y:22.5))
        c.strokePath()
        c.setStrokeColor(NSColor(srgbRed:0.49,green:0.88,blue:0.78,alpha:1).cgColor)
        c.strokeEllipse(in:CGRect(x:17.4,y:13.1,width:6.2,height:6.2))
        NSGraphicsContext.restoreGraphicsState()
        let suffix = scale == 2 ? "@2x" : ""
        try pixels.representation(using:.png,properties:[:])!.write(
            to:directory.appendingPathComponent("icon_\(base)x\(base)\(suffix).png"))
    }
}
