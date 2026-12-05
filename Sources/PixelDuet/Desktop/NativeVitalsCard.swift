#if os(macOS)
import AppKit
import CoreText

/// Fixed-size AppKit content inside the same system glass. The card is created
/// on first use; the live desktop does not need a second UI layout engine.
@MainActor final class NativeVitalsCard: NSView {
    private let state: VitalsPresentation
    private let closeAction: () -> Void
    private let names = ["CPU",DuetCopy.pick("Memory","内存"),DuetCopy.pick("Battery","电量")]
    private let colors = [NSColor(srgbRed:0.79,green:0.41,blue:0.24,alpha:1),
                          NSColor(srgbRed:0.60,green:0.49,blue:0.83,alpha:1),
                          NSColor(srgbRed:0.70,green:0.56,blue:0.30,alpha:1)]
    private let closeButton = NSButton()
    private var rows = [NSAccessibilityElement]()
    override var isFlipped: Bool { true }
    init(state: VitalsPresentation, close: @escaping () -> Void) {
        self.state=state; self.closeAction=close
        super.init(frame:NSRect(x:0,y:0,width:248,height:145))
        closeButton.isBordered=false
        closeButton.title=""
        closeButton.image=Self.symbol("xmark",size:10,weight:.bold)
        closeButton.imagePosition = .imageOnly
        closeButton.bezelStyle = .circular
        closeButton.setAccessibilityLabel(DuetCopy.pick("Close vitals","关闭状态面板"))
        closeButton.target=self; closeButton.action=#selector(closeClicked)
        closeButton.keyEquivalent="\u{1b}"
        closeButton.frame=NSRect(x:209,y:14,width:24,height:24)
        addSubview(closeButton)
        setAccessibilityElement(true);setAccessibilityRole(.group)
        setAccessibilityLabel(DuetCopy.pick("Mac vitals","Mac 状态"))
        rows = names.enumerated().map { index, name in
            let element = NSAccessibilityElement()
            element.setAccessibilityRole(.staticText)
            element.setAccessibilityLabel(name)
            element.setAccessibilityParent(self)
            element.setAccessibilityFrameInParentSpace(NSRect(x:15,y:CGFloat(54 + index * 26),width:218,height:20))
            return element
        }
        setAccessibilityChildren(rows+[closeButton])
        state.didChange = { [weak self] v in
            guard let self else { return }
            let vs=[v.cpu,v.memory,v.battery]
            for i in 0..<3 { rows[i].setAccessibilityValue(vs[i].map{"\(Int($0))%"} ?? (i == 2 ? v.batteryCaption : nil) ?? DuetCopy.pick("Unavailable","暂无读数")) }
            needsDisplay=true
        }
        state.didChange?(state.values)
    }
    required init?(coder: NSCoder) { return nil }
    @objc private func closeClicked(){closeAction()}
    override func viewDidChangeEffectiveAppearance(){super.viewDidChangeEffectiveAppearance();needsDisplay=true}
    private static func symbol(_ name:String,size:CGFloat,weight:NSFont.Weight)->NSImage?{
        NSImage(systemSymbolName:name, accessibilityDescription:nil)?.withSymbolConfiguration(.init(pointSize:size,weight:weight))
    }
    private func drawSymbol(_ name:String,_ r:NSRect,size:CGFloat=12,weight:NSFont.Weight = .regular) {
        guard let image=Self.symbol(name,size:size,weight:weight) else {return}
        let k=min(r.width/image.size.width,r.height/image.size.height)
        let w=image.size.width*k,h=image.size.height*k
        image.draw(in:NSRect(x:r.midX-w/2,y:r.midY-h/2,width:w,height:h),from:.zero,operation:.sourceOver,fraction:1,respectFlipped:true,hints:nil)
    }
    private func text(_ s:String,_ r:NSRect,_ f:NSFont,_ color:NSColor,right:Bool=false) {
        guard let ctx=NSGraphicsContext.current?.cgContext else {return}
        let attributed=NSAttributedString(string:s,attributes:[.font:f,.foregroundColor:color])
        let natural=CTLineCreateWithAttributedString(attributed)
        let width=CGFloat(CTLineGetTypographicBounds(natural,nil,nil,nil))
        let line: CTLine
        if width > r.width {
            let ellipsis=CTLineCreateWithAttributedString(NSAttributedString(string:"…",attributes:[.font:f,.foregroundColor:color]))
            line=CTLineCreateTruncatedLine(natural,Double(r.width),.end,ellipsis) ?? natural
        } else { line=natural }
        let measured=right ? CGFloat(CTLineGetTypographicBounds(line,nil,nil,nil)) : 0
        ctx.saveGState();ctx.clip(to:r)
        ctx.translateBy(x:right ? r.maxX-measured : r.minX,y:r.minY+f.ascender)
        ctx.scaleBy(x:1,y:-1);ctx.textMatrix = .identity;ctx.textPosition = .zero
        CTLineDraw(line,ctx);ctx.restoreGState()
    }
    override func draw(_ dirtyRect:NSRect) {
        let dark=effectiveAppearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua
        let ws=NSWorkspace.shared
        let solid=ws.accessibilityDisplayShouldReduceTransparency || ws.accessibilityDisplayShouldIncreaseContrast
        let fg=dark ? NSColor.white : NSColor(white:0.095,alpha:1)
        let shape=NSBezierPath(roundedRect:bounds.insetBy(dx:0.5,dy:0.5),xRadius:21,yRadius:21)
        NSColor(white:dark ? 0.09 : 0.98,alpha:solid ? 1 : dark ? 0.33 : 0.41).setFill();shape.fill()
        fg.withAlphaComponent(ws.accessibilityDisplayShouldIncreaseContrast ? 0.48 : 0.15).setStroke();shape.stroke()
        drawSymbol("waveform.path.ecg",NSRect(x:15,y:19,width:16,height:14),size:14,weight:.semibold)
        let font=NSFont.systemFont(ofSize:15,weight:.semibold)
        let rounded=font.fontDescriptor.withDesign(.rounded).flatMap{NSFont(descriptor:$0,size:15)} ?? font
        text(DuetCopy.pick("Mac vitals","Mac 状态"),NSRect(x:39,y:16,width:160,height:22),rounded,fg)
        fg.withAlphaComponent(0.10).setFill();NSBezierPath(ovalIn:closeButton.frame).fill()
        let vs=[state.values.cpu,state.values.memory,state.values.battery]
        for i in 0..<3 {
            let y=CGFloat(56+i*26)
            drawSymbol(i == 0 ? "cpu" : i == 1 ? "memorychip" : VitalsPresentation.batterySymbol(vs[i]),NSRect(x:15,y:y+1,width:15,height:12))
            text(names[i],NSRect(x:37,y:y,width:46,height:17),.systemFont(ofSize:11,weight:.medium),fg)
            let track=NSRect(x:89,y:y+5,width:89,height:4)
            fg.withAlphaComponent(0.13).setFill();NSBezierPath(roundedRect:track,xRadius:2,yRadius:2).fill()
            if let value=vs[i],value>0 {var bar=track;bar.size.width *= value/100;colors[i].setFill();NSBezierPath(roundedRect:bar,xRadius:2,yRadius:2).fill()}
            let value=vs[i].map{"\(Int($0))%"} ?? (i==2 ? state.values.batteryCaption : nil) ?? "—"
            let font=NSFont.monospacedDigitSystemFont(ofSize:11,weight:.semibold)
            let space=48.0
            let line=CTLineCreateWithAttributedString(NSAttributedString(string:value,attributes:[.font:font]))
            let textWidth=CGFloat(CTLineGetTypographicBounds(line,nil,nil,nil))
            let fitted=textWidth>space ? NSFont.monospacedDigitSystemFont(ofSize:max(9.24,11*space/textWidth),weight:.semibold) : font
            text(value,NSRect(x:185,y:y,width:space,height:17),fitted,fg,right:true)
        }
    }
}
#endif
