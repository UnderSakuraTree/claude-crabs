import AppKit

private func bitmap(_ w: Int, _ h: Int) -> NSBitmapImageRep {
    NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
                     hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
}

/// `Crabs --preview out.png`：所有动画按统一比例、脚底对齐画在一条基准线上（每段取中间一帧），用来检查缩放
func renderPreview(to url: URL, columns: Int = 6) {
    let names = [Sprites.idle, Sprites.happy, Sprites.alert, Sprites.dizzy, Sprites.sleeping, Sprites.walking]
        + Sprites.working
    let anims = names.compactMap { n in Sprites.named(n).map { (n, $0) } }
    let size = CrabView.localSize
    let label: CGFloat = 14
    let cols = min(columns, anims.count), rows = (anims.count + cols - 1) / cols
    let zoom = 2
    let w = Int(size.width) * cols, h = Int(size.height + label) * rows
    let rep = bitmap(w * zoom, h * zoom)
    rep.size = NSSize(width: w, height: h)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.interpolationQuality = .none
    NSColor(white: 0.96, alpha: 1).setFill()
    NSRect(x: 0, y: 0, width: w, height: h).fill()
    for (i, (name, a)) in anims.enumerated() {
        let col = i % cols, row = i / cols
        let x0 = CGFloat(col) * size.width
        let y0 = CGFloat(rows - 1 - row) * (size.height + label)
        let baseline = y0 + label + CrabView.baseline
        ctx.draw(a.frame(at: a.duration / 2), in: Sprites.drawRect(a, centerX: x0 + size.width / 2, baseline: baseline))
        let text = NSAttributedString(string: name.replacingOccurrences(of: "working-", with: ""),
                                      attributes: [.font: NSFont.systemFont(ofSize: 9), .foregroundColor: NSColor.darkGray])
        let tw = text.size().width
        text.draw(at: NSPoint(x: x0 + (size.width - tw) / 2, y: y0 + 2))
    }
    NSGraphicsContext.restoreGraphicsState()
    try? rep.representation(using: .png, properties: [:])?.write(to: url)
}

/// `Crabs --make-icon Foo.iconset`：用静态 Clawd 生成图标集（再交给 iconutil）
func renderIconSet(to dir: URL) {
    guard let a = Sprites.named(Sprites.base) else { return }
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    for (pt, scales) in [(16, [1, 2]), (32, [1, 2]), (128, [1, 2]), (256, [1, 2]), (512, [1, 2])] {
        for s in scales {
            let px = pt * s
            let rep = bitmap(px, px)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            let ctx = NSGraphicsContext.current!.cgContext
            ctx.interpolationQuality = .none
            let side = CGFloat(px) * 0.86
            let k = side / a.canvas.width
            let rect = CGRect(x: (CGFloat(px) - side) / 2, y: (CGFloat(px) - a.canvas.height * k) / 2,
                              width: side, height: a.canvas.height * k)
            ctx.draw(a.frames[0], in: rect)
            NSGraphicsContext.restoreGraphicsState()
            let file = s == 1 ? "icon_\(pt)x\(pt).png" : "icon_\(pt)x\(pt)@2x.png"
            try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(file))
        }
    }
}

/// `Crabs --preview-edges out.png`：同一帧在四条边上的样子（灰条 = 屏幕边），检查旋转方向
func renderEdgePreview(to url: URL) {
    let names = ["naughty_claude", "web", "a-very-long-project-name"]
    let views: [NSView] = Edge.allCases.enumerated().map { i, e in
        let v = CrabView(frame: NSRect(origin: .zero, size: e.vertical
            ? CGSize(width: CrabView.localSize.height, height: CrabView.localSize.width) : CrabView.localSize))
        v.edge = e
        v.anim = Sprites.named("working-typing")
        v.image = v.anim?.frames[0]
        v.badge = (.systemRed, "!")
        v.nameTag = names[i % names.count]
        v.tagColor = CrabView.palette[i * 3 % CrabView.palette.count]
        return v
    }
    let gap: CGFloat = 20
    let W = views.reduce(0) { $0 + $1.frame.width + gap }, H = views.map(\.frame.height).max()! + 10
    let rep = bitmap(Int(W) * 2, Int(H) * 2)
    rep.size = NSSize(width: W, height: H)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor.white.setFill(); NSRect(x: 0, y: 0, width: W, height: H).fill()
    var x: CGFloat = gap / 2
    for (v, e) in zip(views, Edge.allCases) {
        let f = NSRect(x: x, y: 5, width: v.frame.width, height: v.frame.height)
        NSColor(white: 0.93, alpha: 1).setFill(); f.fill()
        NSColor.darkGray.setFill()
        switch e {   // 屏幕边
        case .bottom: NSRect(x: f.minX, y: f.minY - 3, width: f.width, height: 3).fill()
        case .top: NSRect(x: f.minX, y: f.maxY, width: f.width, height: 3).fill()
        case .left: NSRect(x: f.minX - 3, y: f.minY, width: 3, height: f.height).fill()
        case .right: NSRect(x: f.maxX, y: f.minY, width: 3, height: f.height).fill()
        }
        NSGraphicsContext.current!.cgContext.saveGState()
        NSGraphicsContext.current!.cgContext.translateBy(x: f.minX, y: f.minY)
        v.draw(v.bounds)
        NSGraphicsContext.current!.cgContext.restoreGState()
        x += v.frame.width + gap
    }
    NSGraphicsContext.restoreGraphicsState()
    try? rep.representation(using: .png, properties: [:])?.write(to: url)
}

/// `Crabs --preview-pets out.png`：四家吉祥物的主要动作和授权面板，检查相互的大小、脚底位置和名牌
func renderPetPreview(to url: URL) {
    let names = [Sprites.idle, Sprites.walking, "working-building", "working-debugger", Sprites.happy, Sprites.alert, Sprites.dizzy]
    let size = CrabView.localSize
    let sample = ApprovalRequest(sessionId: "s", agent: "codex", hookPid: 0, createdAt: 0, tool: "Bash",
                                 command: "rm -rf build && make release\necho done", filePath: nil,
                                 reason: "Clean the build directory and rebuild", input: "{}")
    let panel = ApprovalPanel().snapshot(sample, name: "web", more: 1)
    let W = size.width * CGFloat(names.count) + 360, H = size.height * CGFloat(Agent.allCases.count)
    let rep = bitmap(Int(W) * 2, Int(H) * 2)
    rep.size = NSSize(width: W, height: H)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    NSColor(white: 0.93, alpha: 1).setFill()
    NSRect(x: 0, y: 0, width: W, height: H).fill()
    let surfaces = Surface.allCases
    for (row, agent) in Agent.allCases.enumerated() {
        for (col, name) in names.enumerated() {
            let v = CrabView(frame: NSRect(origin: .zero, size: size))
            v.anim = Sprites.anim(name, agent, right: true)
            v.image = v.anim.map { $0.frame(at: $0.duration * 0.4) }
            v.mirrored = agent == .claude && name == Sprites.walking
            v.nameTag = "my-project"
            v.tagSymbol = surfaces[col % surfaces.count].symbol
            v.tagColor = CrabView.palette[(row * 2 + col) % CrabView.palette.count]
            if name == Sprites.happy { v.badge = (.systemGreen, "✓") }
            if name == Sprites.alert { v.badge = (.systemRed, "!") }
            ctx.saveGState()
            ctx.translateBy(x: CGFloat(col) * size.width, y: H - CGFloat(row + 1) * size.height)
            v.draw(v.bounds)
            ctx.restoreGState()
        }
        Sprites.icon(agent)?.draw(in: NSRect(x: W - 350 + CGFloat(row) * 30, y: 8, width: Sprites.icon(agent)!.size.width, height: 16))
    }
    if let panel { panel.draw(in: NSRect(x: W - 350, y: H - panel.size.height - 10, width: panel.size.width, height: panel.size.height)) }
    NSGraphicsContext.restoreGraphicsState()
    try? rep.representation(using: .png, properties: [:])?.write(to: url)
}
