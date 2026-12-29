// Draws the app icon as dark.png and light.png (1024 px).
// Usage: swift draw-icon.swift <output folder> [--full-bleed]
// --full-bleed fills the canvas for AppIcon.icon: macOS cuts the rounded tile itself, and artwork that
// already has one ends up as a small tile inside a bigger one.
import AppKit
let out=CommandLine.arguments[1]
let bleed=CommandLine.arguments.contains("--full-bleed")
let zoom:CGFloat=bleed ? 1024/824 : 1
// lens scale, lens centre x y, handle angle (deg), ++ scale, ++ centre x y
let V:[CGFloat]=[1.45,554,470,45,1.22,554,470]
var Z=V[0]
let ang=V[3] * .pi/180
let cs=CGColorSpace(name:CGColorSpace.sRGB)!
func C(_ h:UInt32,_ a:CGFloat=1)->CGColor{CGColor(colorSpace:cs,components:[CGFloat(h>>16&255)/255,CGFloat(h>>8&255)/255,CGFloat(h&255)/255,a])!}
func G(_ s:[(CGFloat,CGColor)])->CGGradient{CGGradient(colorsSpace:cs,colors:s.map{$0.1} as CFArray,locations:s.map{$0.0})!}
func P(_ x:CGFloat,_ y:CGFloat)->CGPoint{CGPoint(x:x,y:y)}
struct Theme{var name:String;var tile:[(CGFloat,CGColor)];var rim:CGColor;var rimW:CGFloat;var ring:[(CGFloat,CGColor)];var ringEdge:CGColor;var innerEdge:CGColor
 var glass:[(CGFloat,CGColor)];var knob:[(CGFloat,CGColor)];var plusEdge:CGColor;var shadow:CGFloat;var sheen:CGFloat}
let dark=Theme(name:"dark",tile:[(0,C(0x2b2d35)),(0.4,C(0x1f2126)),(1,C(0x0e0f12))],rim:C(0x5a5b60),rimW:6,
 ring:[(0,C(0x6b7077)),(0.25,C(0x7d828a)),(0.5,C(0x9ca1a9)),(0.75,C(0x7d828a)),(1,C(0x6b7077))],ringEdge:C(0xb4b7bd),innerEdge:C(0xc0c3ca),
 glass:[(0,C(0x77797f)),(0.45,C(0x4d5969)),(0.8,C(0x354358)),(1,C(0x323f5d))],knob:[(0,C(0xa6abb3)),(0.6,C(0x80868e)),(1,C(0x5e646b))],plusEdge:C(0xc3c7cf),shadow:0.6,sheen:0.42)
let light=Theme(name:"light",tile:[(0,C(0xffffff)),(0.4,C(0xf7f8fa)),(1,C(0xe7ebf1))],rim:C(0xffffff,0.6),rimW:6,
 ring:[(0,C(0x3a3c42)),(0.25,C(0x5c616b)),(0.5,C(0x8a8f9a)),(0.75,C(0x5c616b)),(1,C(0x3a3c42))],ringEdge:C(0x9a9da3),innerEdge:C(0xeceef2),
 glass:[(0,C(0xf0f3f8)),(0.45,C(0xd6e2f3)),(0.8,C(0xd6e1f3)),(1,C(0xbccbe8))],knob:[(0,C(0x8f949e)),(0.55,C(0x5f646e)),(1,C(0x35373d))],plusEdge:C(0xf4f6fa),shadow:0.28,sheen:0.55)
func plus(_ x:CGFloat,_ g:CGFloat)->CGPath{ // red box origin x, y 483, size 145, arm 48.3; g = growth
 let y:CGFloat=483,s:CGFloat=145,a:CGFloat=48.3
 let p=CGMutablePath()
 let x0=x-g,x1=x+a-g,x2=x+2*a+g,x3=x+s+g,y0=y-g,y1=y+a-g,y2=y+2*a+g,y3=y+s+g
 p.addLines(between:[P(x1,y0),P(x2,y0),P(x2,y1),P(x3,y1),P(x3,y2),P(x2,y2),P(x2,y3),P(x1,y3),P(x1,y2),P(x0,y2),P(x0,y1),P(x1,y1)]);p.closeSubpath();return p}
for var t in [dark,light]{
 t.glass = t.name=="dark" ? [(0,C(0x5a5b60)),(0.45,C(0x36373c)),(0.8,C(0x232428)),(1,C(0x1a1b1e))] : [(0,C(0xffffff)),(0.45,C(0xf1f2f4)),(0.8,C(0xe6e8eb)),(1,C(0xd5d8dd))]
 let c=CGContext(data:nil,width:1024,height:1024,bitsPerComponent:8,bytesPerRow:0,space:cs,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
 c.translateBy(x:0,y:1024);c.scaleBy(x:1,y:-1)
 c.translateBy(x:512,y:512);c.scaleBy(x:zoom,y:zoom);c.translateBy(x:-512,y:-512)
 func clip(_ p:CGPath,_ f:()->Void){c.saveGState();c.addPath(p);c.clip();f();c.restoreGState()}
 let ext:CGGradientDrawingOptions=[.drawsBeforeStartLocation,.drawsAfterEndLocation]
 func lin(_ g:CGGradient,_ a:CGPoint,_ b:CGPoint){c.drawLinearGradient(g,start:a,end:b,options:ext)}
 func shadowed(_ dy:CGFloat,_ blur:CGFloat,_ a:CGFloat,_ f:()->Void){c.saveGState();c.setShadow(offset:CGSize(width:0,height:-dy*Z*zoom),blur:blur*Z*zoom,color:C(0,a));c.beginTransparencyLayer(auxiliaryInfo:nil);f();c.endTransparencyLayer();c.restoreGState()}
 // tile
 let tile=bleed ? CGPath(rect:CGRect(x:99,y:99,width:826,height:826),transform:nil) : NSBezierPath(roundedRect:NSRect(x:100,y:100,width:824,height:824),xRadius:185,yRadius:185).cgPath
 clip(tile){lin(G(t.tile),P(0,100),P(0,924));if bleed{return};c.addPath(tile);c.setStrokeColor(t.rim);c.setLineWidth(t.rimW*2);c.strokePath()}
 c.addPath(tile);c.clip() // keep shadows inside the tile
 Z=V[0]
 c.saveGState();c.translateBy(x:V[1],y:V[2]);c.scaleBy(x:Z,y:Z);c.translateBy(x:-454,y:-438)
 let L=P(454,438),R:CGFloat=200,r:CGFloat=164
 // handle in a local frame: origin at lens centre, +y runs down the handle
 shadowed(14,26,t.shadow){
  c.saveGState();c.translateBy(x:L.x,y:L.y);c.rotate(by:ang)
  let h=CGPath(roundedRect:CGRect(x:-36,y:190,width:72,height:113),cornerWidth:12,cornerHeight:12,transform:nil)
  clip(h){
   // brushed-metal cylinder in the ring's greys, lit from the upper left
   lin(t.name=="dark" ? G([(0,C(0x5f646b)),(0.22,C(0x9ca1a9)),(0.34,C(0xc3c7cd)),(0.5,C(0x8f949c)),(0.8,C(0x646970)),(1,C(0x4a4e55))])
                      : G([(0,C(0x3f4249)),(0.22,C(0x7b808b)),(0.34,C(0xa9aeb8)),(0.5,C(0x6c717c)),(0.8,C(0x44474f)),(1,C(0x2f3137))]),P(-36,0),P(36,0))
   lin(G([(0,C(0,0.45)),(1,C(0,0))]),P(0,196),P(0,222))
  }
  c.translateBy(x:0,y:312)
  let k=CGPath(ellipseIn:CGRect(x:-40,y:-33,width:80,height:66),transform:nil)
  c.rotate(by:0)
  clip(k){c.drawRadialGradient(G(t.knob),startCenter:P(-14,-6),startRadius:0,endCenter:P(-4,0),endRadius:44,options:ext)}
  c.restoreGState()
  // knob glint, placed towards the upper left in icon space
  let kc=P(L.x-sin(ang)*312,L.y+cos(ang)*312)
  c.saveGState();c.translateBy(x:kc.x-8,y:kc.y-15);c.rotate(by:.pi/6);c.setFillColor(C(0xffffff,0.9));c.fillEllipse(in:CGRect(x:-15,y:-9.5,width:30,height:19));c.restoreGState()
 }
 // lens
 let outer=CGPath(ellipseIn:CGRect(x:L.x-R,y:L.y-R,width:2*R,height:2*R),transform:nil)
 let inner=CGPath(ellipseIn:CGRect(x:L.x-r,y:L.y-r,width:2*r,height:2*r),transform:nil)
 shadowed(12,30,t.shadow){clip(outer){lin(G(t.ring),P(L.x-141,L.y-141),P(L.x+141,L.y+141))}
  c.addPath(outer);c.setStrokeColor(t.ringEdge);c.setLineWidth(3);c.strokePath()}
 clip(inner){
  c.drawRadialGradient(G(t.glass),startCenter:P(L.x-50,L.y-66),startRadius:0,endCenter:L,endRadius:r+14,options:ext)
  // crescent, fading towards its lower-left end
  let arc=CGMutablePath();arc.addArc(center:P(L.x,L.y+0),radius:145,startAngle:-.pi*0.79,endAngle:-.pi*0.45,clockwise:false)
  let cres=arc.copy(strokingWithWidth:17,lineCap:.round,lineJoin:.round,miterLimit:1)
  clip(cres){lin(G([(0,C(0xffffff,0)),(0.6,C(0xffffff,0.8)),(1,C(0xffffff,0.95))]),P(335,365),P(470,295))}
 }
 c.addPath(inner);c.setStrokeColor(t.innerEdge);c.setLineWidth(3);c.strokePath()
 // ++ (centred on 660.3, 555.5 in its own frame)
 c.restoreGState();Z=V[4];c.translateBy(x:V[5],y:V[6]);c.scaleBy(x:Z,y:Z);c.translateBy(x:-660.05,y:-555.5)
 let xs:[CGFloat]=[508.7,666.4]
 shadowed(9,20,t.shadow){c.setFillColor(t.plusEdge);for x in xs{c.addPath(plus(x,8));c.fillPath()}}
 for x in xs{clip(plus(x,0)){lin(G([(0,C(0xff545a)),(0.5,C(0xea3a3f)),(1,C(0xcf161e))]),P(0,483),P(0,628))}
  c.addPath(CGPath(roundedRect:CGRect(x:x+54.5,y:489.5,width:36,height:8),cornerWidth:4,cornerHeight:4,transform:nil));c.setFillColor(C(0xffffff,0.38));c.fillPath()}
 let rep=NSBitmapImageRep(cgImage:c.makeImage()!)
 try! rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"\(out)/\(t.name).png"))
}
