#if os(macOS) && CODEX_DESKTOP
import Foundation

/// Orthogonal candidates run through the whitespace between tracks. Prefer
/// clear, short paths and penalize reusing existing line segments.
struct CodexRouter {
    typealias Box = CodexLayout.Box
    typealias Point = (x:Int,y:Int)
    let boxes: [Box]
    let style: CodexStyle
    private(set) var top = Int.max
    private var busy: [(Point,Point)] = []

    init(boxes:[Box],style:CodexStyle) {
        self.boxes = boxes
        self.style = style
    }

    mutating func arrow(_ edge: CodexDiagram.Edge, from a:Box, to b:Box, ink:String) -> CodexLayout.Item {
        let path = route(a,b)
        let start = path[0]
        for (p,q) in zip(path,path.dropFirst()) {
            top = min(top,p.y,q.y)
            busy.append((p,q))
        }
        let mind = style == .mind
        var arrow: CodexLayout.Item = [
            "type":"arrow","x":start.x,"y":start.y,"start":["id":a.key],"end":["id":b.key],
            "points":path.map { [$0.x-start.x,$0.y-start.y] },
            "strokeColor":ink,"strokeWidth":mind && b.depth == 1 ? 3 : 2,
            "roughness":style == .sketch ? 1 : 0
        ]
        // Spline interpolation overshoots long orthogonal legs in Excalidraw.
        // Keep routes angular; only smooth the sampled mind-map curves.
        arrow["roundness"] = mind ? ["type":2] as Any : NSNull() as Any
        arrow["endArrowhead"] = mind ? NSNull() as Any : "arrow" as Any
        if !edge.label.isEmpty {
            let words = CodexLayout.lines(edge.label,units:12).joined(separator:"\n")
            arrow["label"] = ["text":words,"fontSize":edge.label.count > 6 ? 13 : 15,
                              "fontFamily":2,"strokeColor":ink] as [String:Any]
        }
        return arrow
    }

    private func route(_ a:Box,_ b:Box) -> [Point] {
        let sx = (b.x-a.x).signum(), sy = (b.y-a.y).signum()
        let left:Point = (a.x+sx*(a.w/2+7),a.y), right:Point = (b.x-sx*(b.w/2+7),b.y)
        let upper:Point = (a.x,a.y+sy*(a.h/2+7)), lower:Point = (b.x,b.y-sy*(b.h/2+7))
        if style == .mind && sx != 0 && abs(a.x-b.x) <= 316 {
            guard sy != 0 else { return [left,right] }
            // Sample a monotone cubic. Duplicating the first/last y as knots
            // makes Excalidraw draw small loops at shared ports.
            var points = [Point]()
            for i in 0...6 {
                let t = Double(i)/6
                let s = t*t*(3-2*t)
                points.append((left.x+Int((Double(right.x-left.x)*t).rounded()),
                               left.y+Int((Double(right.y-left.y)*s).rounded())))
            }
            return points
        }
        var choices = [[Point]]()
        if sx != 0 {
            if sy == 0 { choices.append([left,right]) }
            else {
                for lane in [(left.x+right.x)/2,left.x+sx*32,right.x-sx*32] {
                    choices.append([left,(lane,left.y),(lane,right.y),right])
                }
            }
        }
        if sy != 0 {
            if sx == 0 { choices.append([upper,lower]) }
            else {
                for lane in [(upper.y+lower.y)/2,upper.y+sy*32,lower.y-sy*32] {
                    choices.append([upper,(upper.x,lane),(lower.x,lane),lower])
                }
            }
        }
        if sx != 0 && sy != 0 {
            choices.append([left,(b.x,a.y),lower])
            choices.append([upper,(a.x,b.y),right])
            let x = left.x+sx*35, y = lower.y-sy*35
            choices.append([left,(x,a.y),(x,y),(b.x,y),lower])
            let u = upper.y+sy*35, v = right.x-sx*35
            choices.append([upper,(a.x,u),(v,u),(v,b.y),right])
        }
        if sx != 0 {
            for sign in [-1,1] {
                let end = sign == -1 ? min(a.top,b.top) : max(a.bottom,b.bottom)
                let lane = end + sign*45
                choices.append([(a.x,a.y+sign*(a.h/2+7)),(a.x,lane),(b.x,lane),(b.x,b.y+sign*(b.h/2+7))])
            }
        }
        if sy != 0 {
            for sign in [1,-1] {
                let end = sign == -1 ? min(a.left,b.left) : max(a.right,b.right)
                let lane = end + sign*53
                choices.append([(a.x+sign*(a.w/2+7),a.y),(lane,a.y),(lane,b.y),(b.x+sign*(b.w/2+7),b.y)])
            }
        }
        let obstacles = boxes.filter { $0.key != a.key && $0.key != b.key }
        if style.isTriptych && sy != 0 {
            // Reserve the horizontal center ports for the primary reading
            // direction. Cross-row links enter via the top or bottom instead.
            let sign = sx == 0 ? 1 : sx
            let distance = abs(a.depth-b.depth)
            if distance == 1 && sx != 0 {
                let y = (upper.y+lower.y)/2
                for n in [70,0,108,-56] {
                    let u = a.x+sx*n, v = b.x-sx*n
                    choices.append([(u,upper.y),(u,y),(v,y),(v,lower.y)])
                }
            }
            if distance > 1 {
                for side in [sign,-sign] {
                    let from = a.x + side*(a.w/4)
                    let to = b.x + (sx == 0 ? side : -sx)*(b.w/4)
                    let p = upper.y + sy*25, q = lower.y - sy*25
                    let lane = a.x + side*(a.w/2+48)
                    for delta in [0,16,-16] {
                        choices.append([(from,upper.y),(from,p),(lane+delta,p),(lane+delta,q),(to,q),(to,lower.y)])
                    }
                }
            }
        }
        var best = [left,right], cost = Int.max
        for candidate in choices {
            var score = (candidate.count-2)*42
            if style.isTriptych {
                if sy != 0 && (candidate.first?.y != upper.y || candidate.last?.y != lower.y) { score += 6_000 }
                if abs(a.depth-b.depth) > 1 && candidate.count != 6 { score += 3_000 }
                if sy == 0 && candidate.count > 2 { score += 900 }
            }
            for (p,q) in zip(candidate,candidate.dropFirst()) {
                let xmin = min(p.x,q.x), xmax = max(p.x,q.x)
                let ymin = min(p.y,q.y), ymax = max(p.y,q.y)
                score += xmax-xmin+ymax-ymin
                if xmax-xmin+ymax-ymin < 18 { score += 140 }
                for o in obstacles where xmin < o.right+13 && xmax > o.left-13 &&
                    ymin < o.bottom+13 && ymax > o.top-13 { score += 100_000 }
                for (u,v) in busy {
                    let ox = min(xmax,max(u.x,v.x))-max(xmin,min(u.x,v.x))
                    let oy = min(ymax,max(u.y,v.y))-max(ymin,min(u.y,v.y))
                    if style.isTriptych && ((ox > 0 && oy > -12) || (oy > 0 && ox > -12)) {
                        score += 1_000
                    }
                    if ox >= 0 && oy >= 0 {
                        score += (ox > 8 || oy > 8) ? 320 : 72
                    }
                }
            }
            if score < cost { cost = score; best = candidate }
        }
        return best
    }
}
#endif
