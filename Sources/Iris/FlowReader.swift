import SwiftUI
import PDFKit

struct FlowReader: NSViewRepresentable {
    let reader: Reader
    let url: URL
    func makeNSView(context: Context) -> FlowPage {
        let page = FlowPage(url: url)
        reader.flow = page
        return page
    }
    func updateNSView(_ view: FlowPage, context: Context) {}
}

// Keep the PDF's own artwork and text layer. A small grayscale preview is
// used only to find margins and blank rows, never to display the document.
@MainActor final class FlowPage: NSView {
    let document: PDFDocument
    private let path: String
    private struct Screen: Hashable, Sendable {
        let page: Int
        let index: Int
    }
    private var images: [Screen: CGImage] = [:]
    private var rendering: [Screen: Task<Void, Never>] = [:]
    private var imageRect = CGRect.zero
    private var selected: PDFSelection?
    private var anchor: CGPoint?
    private var backing: CGFloat = 1
    private var page: Int
    private var offset: CGFloat
    private var bodyCenter: CGFloat = 0
    private var widthFactor: CGFloat = 0.84
    private var measured = NSSize.zero
    private var slices: [CGRect] = []
    private var index = 0
    private struct Layout: Sendable {
        let slices: [CGRect]
        let center: CGFloat
    }
    private let prefetchRadius = 1
    private var layouts: [Int: Layout] = [:]
    private var pending: [Int: Task<Void, Never>] = [:]
    private var cachedAspect: CGFloat = 0

    init(url: URL) {
        document = PDFDocument(url: url) ?? PDFDocument()
        path = url.path
        let prefs = UserDefaults.standard
        page = min(max(0, prefs.integer(forKey: "page:" + path)), max(0, document.pageCount-1))
        offset = prefs.integer(forKey: "screenPage:" + path) == page ? prefs.double(forKey: "screenTop:" + path) : 0
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.white.cgColor
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        guard bounds.width > 100, bounds.height > 100, measured != bounds.size else { return }
        measured = bounds.size
        invalidateImages()
        rebuild()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        guard let scale = window?.backingScaleFactor, scale != backing else { return }
        backing = scale
        invalidateImages()
        measured = .zero
        needsLayout = true
    }

    private func invalidateImages() {
        for task in rendering.values { task.cancel() }
        rendering.removeAll()
        images.removeAll()
    }

    func zoom(_ factor: CGFloat) {
        invalidateImages()
        widthFactor = factor == 0 ? 0.84 : min(1, max(0.35, widthFactor * factor))
        rebuild()
    }

    private func rebuild() {
        guard let original = document.page(at: page) else { return }
        backing = window?.backingScaleFactor ?? 1
        let box = original.bounds(for: .cropBox)
        let width = max(1, (bounds.width-40)*widthFactor)
        let aspect = max(1,bounds.height-60) / width
        if cachedAspect != aspect {
            layouts.removeAll()
            for job in pending.values { job.cancel() }
            pending.removeAll()
            cachedAspect = aspect
        }
        layouts = layouts.filter { abs($0.key-page) <= prefetchRadius }
        for number in Array(pending.keys) where abs(number-page) > prefetchRadius || number == page {
            pending.removeValue(forKey: number)?.cancel()
        }
        if let cached = layouts[page] {
            bodyCenter = cached.center
            slices = cached.slices
        } else {
            bodyCenter = box.midX
            slices = [box]
            if original.rotation == 0, let pdf = original.pageRef, box.width > 0, box.height > 0 {
                slices = Self.divide(pdf, box, aspect: aspect, center: &bodyCenter)
            }
            layouts[page] = Layout(slices: slices, center: bodyCenter)
        }
        for distance in 1...prefetchRadius {
            for number in [page + distance, page - distance] where (0..<document.pageCount).contains(number) {
                prefetch(number, aspect: aspect)
            }
        }
        index = slices.lastIndex { (box.maxY-$0.maxY)/max(1,box.height) <= offset + 0.0001 } ?? 0
        show()
    }

    private func prefetch(_ number: Int, aspect: CGFloat) {
        guard layouts[number] == nil, pending[number] == nil,
              let original = document.page(at: number), original.rotation == 0 else { return }
        let box = original.bounds(for: .cropBox)
        guard box.width > 0, box.height > 0 else { return }
        let url = URL(fileURLWithPath: path)
        // Each worker owns its PDF. No PDFKit objects cross thread boundaries.
        let priority: TaskPriority = abs(number - page) == 1 ? .userInitiated : .utility
        pending[number] = Task.detached(priority: priority) { [weak self] in
            guard !Task.isCancelled else { return }
            let result: Layout? = autoreleasepool {
                guard let file = CGPDFDocument(url as CFURL),
                      let pdf = file.page(at: number+1) else { return nil }
                var center = box.midX
                let slices = Self.divide(pdf, box, aspect: aspect, center: &center)
                return Layout(slices: slices, center: center)
            }
            await self?.finishPrefetch(result, number: number, aspect: aspect)
        }
    }

    private func finishPrefetch(_ result: Layout?, number: Int, aspect: CGFloat) {
        guard !Task.isCancelled, cachedAspect == aspect, (1...prefetchRadius).contains(abs(number-page)) else { return }
        pending[number] = nil
        layouts[number] = result
        prepareNeighbors()
    }

    nonisolated private static func divide(_ pdf: CGPDFPage, _ box: CGRect, aspect: CGFloat, center: inout CGFloat) -> [CGRect] {
        let scale = 1000 / max(box.width,box.height)
        let w = Int(ceil(box.width*scale)), h = Int(ceil(box.height*scale))
        guard w > 0, h > 0, let ctx = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,
            bytesPerRow:w,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:0), let data = ctx.data else { return [box] }
        ctx.setFillColor(gray:1,alpha:1)
        ctx.fill(CGRect(x:0,y:0,width:w,height:h))
        ctx.scaleBy(x:scale,y:scale)
        ctx.translateBy(x:-box.minX,y:-box.minY)
        ctx.drawPDFPage(pdf)
        let pixels = data.assumingMemoryBound(to: UInt8.self)
        var ink = [Int](repeating:0,count:h)
        var left = w, right = 0
        var starts = [Int](), ends = [Int]()
        for y in 0..<h {
            if y % 32 == 0 && Task.isCancelled { return [box] }
            var a = w, b = 0, strokes = 0
            for x in 0..<w where pixels[y*w+x] < 240 {
                ink[y] += 1
                if x == 0 || pixels[y*w+x-1] >= 240 { strokes += 1 }
                a = min(a,x); b = max(b,x+1)
                left = min(left,x)
                right = max(right,x+1)
            }
            if y > h/10, y < h*9/10, strokes > w/22, b-a > w/2 {
                starts.append(a)
                ends.append(b)
            }
        }
        guard let first = ink.firstIndex(where: { $0 > 0 }),
              let last = ink.lastIndex(where: { $0 > 0 }) else { return [box] }
        // Dense rows vote for the body edges. Ignore isolated folios and
        // sparse marks, but retain them inside the displayed PDF crop.
        if starts.count > 6 {
            let a = starts.sorted()[starts.count/10]
            let b = ends.sorted()[ends.count*8/10]
            center = box.minX + CGFloat(a+b)/(2*scale)
        } else { center = box.minX + CGFloat(left+right)/(2*scale) }
        let pad = max(6,(w/2-(right-left))/2)
        left = max(0,left-pad)
        right = min(w,right+pad)
        let height = max((last-first+15)/3,Int(CGFloat(right-left)*aspect))
        var top = max(0,first-6)
        let bottom = min(h,last+7)
        var result = [CGRect]()
        while top < bottom {
            var end = min(bottom,top+height)
            if end < bottom {
                // Balance the screens, then prefer a nearby gap between lines.
                let count = (bottom-top+height-1)/height
                let ideal = top+(bottom-top)/count
                let low = max(top+1,ideal-height/8,bottom-(count-1)*height)
                let high = min(end,ideal+height/8)
                end = (low...high).min { a,b in
                    func cost(_ y: Int) -> Int {
                        (ink[y-1]+ink[y]+ink[min(h-1,y+1)])*h + abs(y-ideal)
                    }
                    return cost(a) < cost(b)
                } ?? end
            }
            let rect = CGRect(x:box.minX+CGFloat(left)/scale,y:box.minY+CGFloat(h-end)/scale,
                              width:CGFloat(right-left)/scale,height:CGFloat(end-top)/scale)
            result.append(rect.intersection(box))
            top = end
        }
        return result
    }

    private var current: Screen { Screen(page: page, index: index) }

    private func frameFor(_ slice: CGRect, center: CGFloat) -> CGRect {
        let shift = slice.midX - center
        let scale = min((bounds.width-40)*widthFactor/max(1,slice.width),
                        (bounds.width-12)/(slice.width+2*abs(shift)),
                        (bounds.height-60)/max(1,slice.height))
        return CGRect(x:bounds.midX+(shift-slice.width/2)*scale,
                      y:bounds.midY-6-slice.height*scale/2,
                      width:slice.width*scale,height:slice.height*scale)
    }

    nonisolated private static func raster(_ pdf: CGPDFPage, slice: CGRect, size: CGSize, backing: CGFloat) -> CGImage? {
        let w = max(1,Int(ceil(size.width*backing)))
        let h = max(1,Int(ceil(size.height*backing)))
        guard let ctx = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,
            space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let rect = CGRect(x:0,y:0,width:w,height:h)
        ctx.setFillColor(gray:1,alpha:1)
        ctx.fill(rect)
        if pdf.rotationAngle == 0 {
            ctx.scaleBy(x:CGFloat(w)/slice.width,y:CGFloat(h)/slice.height)
            ctx.translateBy(x:-slice.minX,y:-slice.minY)
        } else {
            ctx.concatenate(pdf.getDrawingTransform(.cropBox,rect:rect,rotate:0,preserveAspectRatio:true))
        }
        ctx.drawPDFPage(pdf)
        return ctx.makeImage()
    }

    private func prepareNeighbors() {
        var wanted: Set<Screen> = [current]
        for step in [-1,1] {
            if slices.indices.contains(index+step) {
                wanted.insert(Screen(page:page,index:index+step))
            } else if let adjacent = layouts[page+step] {
                wanted.insert(Screen(page:page+step,index:step < 0 ? adjacent.slices.count-1 : 0))
            }
        }
        images = images.filter { wanted.contains($0.key) }
        for key in Array(rendering.keys) where !wanted.contains(key) || key == current {
            rendering.removeValue(forKey:key)?.cancel()
        }
        for key in wanted where key != current && images[key] == nil && rendering[key] == nil {
            guard let layout = layouts[key.page] else { continue }
            let slice = layout.slices[key.index]
            let size = frameFor(slice,center:layout.center).size
            let url = URL(fileURLWithPath:path)
            let density = backing
            rendering[key] = Task.detached(priority:.userInitiated) { [weak self] in
                guard !Task.isCancelled else { return }
                let image = autoreleasepool { () -> CGImage? in
                    guard let doc = CGPDFDocument(url as CFURL), let pdf = doc.page(at:key.page+1),
                          !Task.isCancelled else { return nil }
                    return Self.raster(pdf,slice:slice,size:size,backing:density)
                }
                await self?.store(image, for:key)
            }
        }
    }

    private func store(_ image: CGImage?, for key: Screen) {
        guard !Task.isCancelled else { return }
        rendering[key] = nil
        images[key] = image
    }

    private func show() {
        guard let original = document.page(at:page), let pdf = original.pageRef else { return }
        let box = original.bounds(for:.cropBox)
        let slice = slices[index]
        imageRect = frameFor(slice,center:bodyCenter)
        selected = nil
        anchor = nil
        if images[current] == nil {
            images[current] = Self.raster(pdf,slice:slice,size:imageRect.size,backing:backing)
        }
        needsDisplay = true
        prepareNeighbors()
        offset = (box.maxY-slice.maxY)/max(1,box.height)
        let prefs = UserDefaults.standard
        prefs.set(page,forKey:"page:"+path)
        prefs.set(page,forKey:"screenPage:"+path)
        prefs.set(offset,forKey:"screenTop:"+path)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.setFill()
        dirtyRect.fill()
        guard let image = images[current], let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.draw(image,in:imageRect)
        guard let selected, let original = document.page(at:page) else { return }
        ctx.saveGState()
        ctx.clip(to:imageRect)
        ctx.concatenate(transform(original))
        selected.draw(for:original,active:true)
        ctx.restoreGState()
    }

    private func transform(_ original: PDFPage) -> CGAffineTransform {
        if original.rotation != 0, let pdf = original.pageRef {
            return pdf.getDrawingTransform(.cropBox,rect:imageRect,rotate:0,preserveAspectRatio:true)
        }
        let slice = slices[index]
        return CGAffineTransform(translationX:imageRect.minX,y:imageRect.minY)
            .scaledBy(x:imageRect.width/slice.width,y:imageRect.height/slice.height)
            .translatedBy(x:-slice.minX,y:-slice.minY)
    }

    private func point(_ event: NSEvent, on original: PDFPage) -> CGPoint {
        var p = convert(event.locationInWindow,from:nil)
        p.x = min(imageRect.maxX,max(imageRect.minX,p.x))
        p.y = min(imageRect.maxY,max(imageRect.minY,p.y))
        return p.applying(transform(original).inverted())
    }

    override func mouseDown(with event: NSEvent) {
        guard let original = document.page(at:page) else { return }
        let p = point(event,on:original)
        anchor = p
        selected = event.clickCount >= 3 ? original.selectionForLine(at:p)
                 : event.clickCount == 2 ? original.selectionForWord(at:p) : nil
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let anchor, let original = document.page(at:page) else { return }
        selected = original.selection(from:anchor,to:point(event,on:original))
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        anchor = nil
        copySelection(selected?.string)
    }

    func turn(_ forward: Bool) {
        let step = forward ? 1 : -1
        if slices.indices.contains(index+step) {
            index += step
            show()
        } else if (0..<document.pageCount).contains(page+step) {
            page += step
            offset = forward ? 0 : 1
            rebuild()
        }
    }

    func showMatch(_ selection: PDFSelection, on target: PDFPage) {
        let bounds = selection.bounds(for: target)
        jump(to: PDFDestination(page: target, at: CGPoint(x: bounds.midX, y: bounds.midY)))
        selected = selection
        needsDisplay = true
    }

    func jump(to destination: PDFDestination) {
        guard let target = destination.page, target.document === document else { return }
        page = document.index(for: target)
        let box = target.bounds(for: .cropBox)
        let y = destination.point.y
        offset = y > box.minY && y < box.maxY ? (box.maxY - y) / box.height : 0
        rebuild()
    }

    func chapter(_ forward: Bool) {
        let starts = Reader.chapterStarts(document)
        let target = forward ? starts.filter { $0 > page }.min()
            : starts.filter { $0 < page || ($0 == page && index > 0) }.max()
        guard let target else { return }
        page = target
        offset = 0
        rebuild()
    }
}
