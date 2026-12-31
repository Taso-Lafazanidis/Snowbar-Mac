import AppKit
let output = URL(fileURLWithPath:".build/Snowbar.iconset",isDirectory:true)
try FileManager.default.createDirectory(at:output,withIntermediateDirectories:true)
for n in [16,32,128,256,512] {
    for scale in [1,2] {
        let px = n*scale
        let rep = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:px,pixelsHigh:px,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:rep)
        let ctx = NSGraphicsContext.current!.cgContext
        ctx.scaleBy(x:CGFloat(px)/100,y:CGFloat(px)/100)
        func color(_ hex:Int) -> CGColor {
            CGColor(red:Double(hex >> 16)/255,green:Double(hex >> 8 & 255)/255,blue:Double(hex & 255)/255,alpha:1)
        }
        ctx.addPath(CGPath(roundedRect:CGRect(x:6,y:6,width:88,height:88),cornerWidth:21,cornerHeight:21,transform:nil))
        ctx.clip()
        ctx.setFillColor(color(0x20345D)); ctx.fill(CGRect(x:0,y:0,width:100,height:100))
        ctx.setFillColor(color(0xFFE0AB)); ctx.fillEllipse(in:CGRect(x:59,y:61,width:18,height:18))
        func shape(_ xy:[Double],_ col:Int) {
            ctx.beginPath()
            ctx.move(to:CGPoint(x:xy[0],y:xy[1]))
            for i in stride(from:2,to:xy.count,by:2) { ctx.addLine(to:CGPoint(x:xy[i],y:xy[i+1])) }
            ctx.closePath()
            ctx.setFillColor(color(col)); ctx.fillPath()
        }
        shape([0,20,42,74,60,47,70,54,100,20,100,0,0,0],0x769AE2)
        shape([0,20,42,74,34,39,44,43,18,14],0xC0D9FF)
        shape([20,45,42,74,60,47,44,57,46,48,37,58],0xFFFFFF)
        shape([0,25,24,33,48,21,72,44,100,20,100,0,0,0],0x365993)
        shape([0,8,23,21,49,13,78,25,100,21,100,0,0,0],0x182A4C)
        let name = "icon_\(n)x\(n)"+(scale == 2 ? "@2x":"")+".png"
        try rep.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent(name))
    }
}
