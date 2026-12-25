// Run swift brand/export.swift from mobile on macOS.
import AppKit
let source = try String(contentsOfFile:"brand/mark.svg",encoding:.utf8)
let clear = source.components(separatedBy:"\n").filter{!$0.contains("<rect")}.joined(separator:"\n")
func save(_ svg:String,_ path:String,_ width:Int,_ height:Int,_ alpha:Bool=false) throws {
 let image=NSImage(data:Data(svg.utf8))!
 let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:width,pixelsHigh:height,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
 NSGraphicsContext.saveGraphicsState()
 NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:rep)
 image.draw(in:NSRect(x:0,y:0,width:width,height:height))
 NSGraphicsContext.restoreGraphicsState()
 let rgb=CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
 rgb.draw(rep.cgImage!,in:CGRect(x:0,y:0,width:width,height:height))
 let output=alpha ? rep : NSBitmapImageRep(cgImage:rgb.makeImage()!)
 try output.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:path))
}
try save(source,"brand/icon.png",512,512)
try clear.write(toFile:"brand/symbol.svg",atomically:true,encoding:.utf8)
try save(clear,"brand/symbol.png",512,512,true)
for root in ["android/app/src/main/res","ios/Runner/Assets.xcassets","macos/Runner/Assets.xcassets","web","../alerts-pwa/public"] {
 for case let file as String in FileManager.default.enumerator(atPath:root)! where file.hasSuffix(".png") {
 let path=root+"/"+file
 guard file.contains("Icon") || file.contains("icon") || file.contains("ic_launcher") || file.contains("LaunchImage") else {continue}
 let old=NSBitmapImageRep(data:try Data(contentsOf:URL(fileURLWithPath:path)))!
 let size=file.contains("LaunchImage") ? (file.contains("3x") ? 288 : file.contains("2x") ? 192 : 96) : old.pixelsWide
 try save(source,path,size,size)
 }
}
for (mode,ink) in [("light","#101936"),("dark","#ffffff")] {
 let svg=source.replacingOccurrences(of:"width=\"1024\" height=\"1024\" viewBox=\"0 0 100 100\"",with:"width=\"904\" height=\"200\" viewBox=\"0 0 452 100\"").replacingOccurrences(of:"<rect width",with:"<rect rx=\"24\" width").replacingOccurrences(of:"</svg>",with:"<text x=\"118\" y=\"73\" font-family=\"Helvetica Neue,Arial,sans-serif\" font-weight=\"700\" font-size=\"64\" fill=\"\(ink)\">DuitSense</text></svg>")
 try svg.write(toFile:"brand/wordmark-\(mode).svg",atomically:true,encoding:.utf8)
}
