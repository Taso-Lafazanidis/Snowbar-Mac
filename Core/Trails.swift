import Foundation
import CoreGraphics
import Compression

struct SkiArea: Decodable, Identifiable, Sendable, Hashable {
    let id, name: String
    let lat,lon:Double
    var resort:String?
    let offset,size,length:Int
    func distance(_ r:Resort) -> Double {
        111.195 * hypot(lat-r.latitude,(lon-r.longitude)*cos(lat * .pi/180))
    }
}

struct Trail:Decodable,Sendable {
    let name,grade:String
    let area:Bool
    let points:[[Int]]
    var isLift:Bool { grade == "lift" }
    func sameRoute(as other:Trail)->Bool {
        !name.isEmpty && name==other.name && isLift==other.isLift
    }
    var title:String { name.isEmpty ? (isLift ? "Unnamed lift":"Unnamed run") : name }
    var rating:String {
        switch grade {
        case "novice","easy": "Easier"
        case "intermediate": "Intermediate"
        case "advanced": "Advanced"
        case "expert","extreme": "Expert"
        case "lift": "Lift"
        case "freeride": "Freeride"
        default: "Unrated"
        }
    }
}

struct SkiMap:Decodable,Sendable {
    let north:Double
    let paths:[Trail]
    private enum CodingKeys:String,CodingKey {case paths,north}
    var hunterPanorama=false
    var scenic=false
    var markers=[Int]()
    var ridge:TrailRidge { hunterPanorama ? TrailRidge(points:HunterPanorama.skyline()) : TrailRidge(paths,scenic:scenic) }
    var namedRuns:[String] {
        Set(paths.filter{ !$0.isLift && !$0.name.isEmpty }.map(\.name)).sorted{ $0.localizedStandardCompare($1) == .orderedAscending }
    }
}

struct TrailAtlas:Sendable {
    static let shared = TrailAtlas(directory:Bundle.main.resourceURL)
    let index:[SkiArea]
    private let file:URL?
    init(directory:URL?) {
        file = directory?.appendingPathComponent("Trails.pack")
        if let url = directory?.appendingPathComponent("Trails.json"),
           let data = try? Data(contentsOf:url), let entries = try? JSONDecoder().decode([SkiArea].self,from:data) {
            index = entries.map{ entry in
                var result=entry
                if let spec=EpicMountain.byArea[entry.id] { result.resort=spec.id }
                return result
            }
        }
        else { index = [] }
    }
    func nearby(_ resort:Resort) -> [SkiArea] {
        if let match = index.first(where:{$0.resort == resort.id}) { return [match] }
        return index.filter{ $0.distance(resort)<25 }.sorted{ $0.distance(resort)<$1.distance(resort) }
    }
    func load(_ entry:SkiArea) throws -> SkiMap {
        guard let file, entry.offset >= 0, entry.size>0, entry.length>0,
              entry.length <= 32_000_000,entry.size <= 16_000_000 else { throw CocoaError(.fileReadCorruptFile) }
        let handle = try FileHandle(forReadingFrom:file)
        defer { try? handle.close() }
        try handle.seek(toOffset:UInt64(entry.offset))
        guard let input = try handle.read(upToCount:entry.size), input.count == entry.size else { throw CocoaError(.fileReadCorruptFile) }
        var data = Data(count:entry.length)
        let read = data.withUnsafeMutableBytes { (out:UnsafeMutableRawBufferPointer) in
            input.withUnsafeBytes { (src:UnsafeRawBufferPointer) in
                compression_decode_buffer(out.bindMemory(to:UInt8.self).baseAddress!,entry.length,src.bindMemory(to:UInt8.self).baseAddress!,entry.size,nil,COMPRESSION_ZLIB)
            }
        }
        guard read == entry.length else { throw CocoaError(.fileReadCorruptFile) }
        let m = try JSONDecoder().decode(SkiMap.self,from:data)
        guard !m.paths.isEmpty, m.paths.allSatisfy({ $0.points.count>1 && $0.points.allSatisfy{$0.count==3} }) else { throw CocoaError(.fileReadCorruptFile) }
        if entry.resort=="hunter",
           let panorama=HunterPanorama.layout(m,from:file.deletingLastPathComponent().appendingPathComponent("Hunter.json")) {
            return panorama
        }
        return m
    }
}

struct MapScene:Sendable {
    let title:String
    let map:SkiMap
    let ridge:TrailRidge
    // Prepared off the main thread once per area, reused for hover, pan and zoom.
    let names:[String]
    private let extent:CGRect
    let pathBounds:[CGRect]
    init(_ title:String,_ map:SkiMap) {
        self.title=title
        self.map=map
        self.ridge=map.ridge
        names=map.namedRuns
        extent=TrailProjection.extent(map.paths)
        pathBounds=map.paths.map{TrailProjection.extent([$0])}
    }
    func projection(size:CGSize,zoom:Double=1,pan:CGSize = .zero)->TrailProjection {
        TrailProjection(map,size:size,zoom:zoom,pan:pan,extent:extent)
    }
    func nearest(_ point:CGPoint,using projection:TrailProjection)->Int? {
        projection.nearest(point,in:map,pathBounds:pathBounds)
    }

    static func scenes(_ raw:SkiMap,area:SkiArea)->[MapScene] {
        guard let spec=EpicMountain.byArea[area.id],spec.id != "hunter" else {
            return [MapScene("Trail map",raw)]
        }
        let custom=faces(spec.id)
        if !custom.isEmpty {
            let groups=Dictionary(grouping:raw.paths){group($0,spec.id,raw.north)}
            if groups.count==custom.count && groups.values.allSatisfy({!$0.isEmpty}) {
                return custom.enumerated().map { i,face in
                    let section=SkiMap(north:raw.north,paths:groups[i]!)
                    return MapScene(face.title,render(section,face))
                }
            }
        }
        let front=Face("Front",spec.front,spec.depth,spec.height,spec.anchors)
        return [MapScene(front.title,render(raw,front,whistler:spec.id=="whistler"))]
    }

    // Area selectors are only for distinct terrain. Each path belongs to one area.
    static func areaCount(_ id:String)->Int { max(1,faces(id).count) }
    private struct Face {
        let title:String
        let bearing,depth,height:Double
        let anchors:[String]
        init(_ name:String,_ angle:Double,_ mix:Double,_ vertical:Double,_ labels:[String]){
            title=name; bearing=angle; depth=mix; height=vertical; anchors=labels
        }
    }
    private static func faces(_ id:String)->[Face] {
        switch id {
        case "park-city":
            return [Face("Park City",208,46,84,["Crescent","McConkey","Jupiter Lift"]),
                    Face("Canyons",250,40,81,["Super Condor","Tombstone","Ninety-Nine 90"])]
        case "vail":
            return [Face("Front",172,34,78,["Northwoods","Gondola One","Eagle Bahn"]),
                    Face("Bowls",12,39,70,["Sun Down Express","High Noon","Orient Express"]),
                    Face("Blue Sky",139,45,76,["Skyline Express","Pete's Express"])]
        case "keystone":
            return [Face("Dercum",171,48,87,["River Run","Peru Express"]),
                    Face("North Peak",119,39,81,["Santiago","Bergman Express","Ruby Express"]),
                    Face("Outback",100,46,76,["Outback Express"])]
        case "stevens-pass":
            return [Face("Front",183,48,83,["Kehr","Skyline Express","Hogsback"]),
                    Face("Mill Valley",301,45,78,["Southern Cross","Jupiter"])]
        case "mount-snow":
            return [Face("Front",251,43,80,["Bluebird","Nitro Express"]),
                    Face("North",177,53,81,["Outpost","Challenger"]),
                    Face("Sunbrook",200,32,79,["Sunbrook","Beartrap"])]
        default:return []
        }
    }

    private static func group(_ path:Trail,_ id:String,_ north:Double)->Int {
        // Local coordinates in metres, west and north positive.
        let c=cos(north),s=sin(north)
        let count=Double(path.points.count)
        let x=Double(path.points.reduce(0){$0+$1[0]})/count
        let y=Double(path.points.reduce(0){$0+$1[1]})/count
        let west = -c*x-s*y, up=s*x-c*y
        switch id {
        case "park-city":
            return up + west < -1410 ? 0:1
        case "vail":
            if up < -3000 {return 2}
            if path.name=="Lost Boy" || path.name=="Ptarmigan Ridge" {return 0}
            if path.name.contains("Poppyfields") || path.name=="Wapiti" {return 1}
            return up < -805 || west < -2650 ? 1:0
        case "keystone":
            if up < -2250 && west > -2020 {return 2}
            return up < 180 ? 1:0
        case "stevens-pass":
            if path.name.contains("Tye") || path.name.contains("Skid Road") {return 0}
            return west < -350 && up < 400 || up < -495 && west < 0 ? 1:0
        case "mount-snow":
            if west > 600 && up > 0 {return 1}
            if west > -60 && up < -280 {return 2}
            return 0
        default:return 0
        }
    }
    // Orthographic schematic. Rotate once around the vertical axis, then
    // blend depth with real sampled height. Project identical junctions alike.
    private static func render(_ raw:SkiMap,_ spec:Face,whistler:Bool=false)->SkiMap {
        let angle = -raw.north - spec.bearing * .pi/180
        let c=cos(angle),s=sin(angle)
        let rotated=raw.paths.map { trail in trail.points.map { p in
            let x=Double(p[0]),y=Double(p[1])
            return (x*c-y*s,x*s+y*c,Double(p[2]))
        }}
        let all=rotated.flatMap{$0}
        let xs=all.map{$0.0},ys=all.map{$0.1},zs=all.map{$0.2}
        let loX=xs.min()!,loY=ys.min()!,hiZ=zs.max()!
        let width=max(1,xs.max()!-loX),depth=max(1,ys.max()!-loY),relief=max(1,hiZ-zs.min()!)
        let mix=spec.depth/100
        let projected=all.map{mix*($0.1-loY)/depth+(1-mix)*(hiZ-$0.2)/relief}
        let range=max(0.01,projected.max()!-projected.min()!)
        let trails=zip(raw.paths,rotated).map{ trail,coords in
            let points=coords.map{x,y,z in
                var u=Double(1800)*(x-loX)/width
                var v=10*spec.height*(mix*(y-loY)/depth+(1-mix)*(hiZ-z)/relief)/range
                if whistler {
                    // Narrow the Fitzsimmons valley in the panorama, opening space for
                    // both trail fans. Ease the far glacier down from Blackcomb's crest.
                    let t=(u-900)/900
                    u=900+900*(t-0.47*t*exp(-6*t*t))
                    v+=145*pow(max(0,1-u/305),2)
                }
                return [Int(u.rounded()),Int(v.rounded()),Int(z)]
            }
            return Trail(name:trail.name,grade:trail.grade,area:trail.area,points:points)
        }
        var map=SkiMap(north:raw.north+angle,paths:trails)
        map.scenic=true
        map.markers=spec.anchors.compactMap { name in
            trails.firstIndex{ t in t.isLift && (t.name==name || (Int(name)==nil && t.name.contains(name))) }
        }
        return map
    }
}

// Hunter faces the viewer in this schematic. Its coordinates are drawing
// units, not geographic positions. Keep the original catalog and report keys.
enum HunterPanorama {
    static func layout(_ source:SkiMap,from url:URL)->SkiMap? {
        guard let data=try? Data(contentsOf:url),
              var lines=try? JSONDecoder().decode([String:[[Int]]].self,from:data),
              lines.count==source.paths.count else { return nil }
        var trails=[Trail]()
        for t in source.paths {
            let ends=t.points[0].prefix(2)+t.points[t.points.count-1].prefix(2)
            let key=t.name+"@"+ends.map{String($0)}.joined(separator:",")
            // A changed atlas must never mix two coordinate systems.
            guard let nodes=lines.removeValue(forKey:key),nodes.count>1,
                  nodes.allSatisfy({$0.count==2}) else {return nil}
            var samples=[[Int]]()
            for i in 0..<(nodes.count-1) {
                let a=nodes[max(0,i-1)],b=nodes[i],c=nodes[i+1],d=nodes[min(i+2,nodes.count-1)]
                let count=t.isLift ? 12:6
                for j in 0..<count {
                    let u=Double(j)/Double(count)
                    // Cubic interpolation passes through each shared junction.
                    func axis(_ k:Int)->Int {
                        let linear=Double(b[k])+u*Double(c[k]-b[k])
                        if t.isLift {return Int(linear.rounded())}
                        let m=Double(c[k]-a[k])*0.36
                        let n=Double(d[k]-b[k])*0.36
                        let h=u*u*(3-2*u)
                        let v=Double(b[k])+h*Double(c[k]-b[k])+u*(1-u)*((1-u)*m-u*n)
                        return Int(v.rounded())
                    }
                    samples.append([axis(0),axis(1)])
                }
            }
            samples.append(nodes[nodes.count-1])
            trails.append(Trail(name:t.name == "Sleepy Hallow" ? "Sleepy Hollow" : t.name,grade:t.grade,area:t.area,points:samples))
        }
        return SkiMap(north:source.north,paths:trails,hunterPanorama:true)
    }

    // Hunter East, the saddle, the summit shelf above F and KF, then Hunter West.
    static func skyline()->[CGPoint] {
        let knots:[(Double,Double)]=[
            (-1500,1250),(-120,640),(100,486),(233,396),(346,349),(403,357),
            (478,403),(525,449),(592,459),(680,441),(771,430),(844,393),
            (918,321),(992,232),(1054,175),(1115,150),(1190,143),
            (1280,143),(1370,141),(1450,143),(1520,150),(1610,172),
            (1685,205),(1763,261),(1827,336),(1885,433),(1960,561),
            (2080,668),(3350,1270)]
        var points=[CGPoint]()
        var i=1
        for x in stride(from:-1500.0,through:3340.0,by:20.0) {
            while x>knots[i].0 {i+=1}
            let a=knots[i-1],b=knots[i]
            let y=a.1+(b.1-a.1)*(x-a.0)/(b.0-a.0)
            points.append(CGPoint(x:x,y:y))
        }
        return points
    }
}

// A decorative skyline in the map's own coordinates. The upper envelope
// includes every segment, even a long lift with only two endpoints.
struct TrailRidge:Sendable {
    let points:[CGPoint]
    static func unit(_ bounds:CGRect) -> CGFloat { max(bounds.height,bounds.width * 0.65) }
    init(points:[CGPoint]) { self.points=points }
    init(_ paths:[Trail],scenic:Bool=false) {
        let bounds=TrailProjection.extent(paths)
        let step=Self.unit(bounds)/48
        let count=Int(ceil(bounds.width/step))+1
        var roof=Array(repeating:CGFloat.infinity,count:count)
        for path in paths {
            var previous:CGPoint?
            for p in path.points {
                let b=CGPoint(x:(CGFloat(p[0])-bounds.minX)/step,y:CGFloat(p[1]))
                let a=previous ?? b
                previous=b
                // A steep switchback can have its highest point between samples.
                let column=min(count-1,Int(b.x.rounded()))
                roof[column]=min(roof[column],b.y)
                let left=min(a.x,b.x),right=max(a.x,b.x)
                for i in Int(left)...min(count-1,Int(ceil(right))) {
                    let t=a.x == b.x ? 0 : min(1,max(0,(CGFloat(i)-a.x)/(b.x-a.x)))
                    roof[i]=min(roof[i],a.y+(b.y-a.y)*t)
                }
            }
        }
        // Limit the slope between neighboring samples to bridge gaps in the atlas.
        let summit=roof.indices.min{roof[$0]<roof[$1]} ?? 0
        for i in 1..<count { roof[i]=min(roof[i],roof[i-1]+step*0.83) }
        for i in (0..<(count-1)).reversed() { roof[i]=min(roof[i],roof[i+1]+step*0.83) }
        if scenic {
            // Trace the terrain envelope, easing sharp corners without
            // introducing artificial peaks above a flat lodge or ridgeline.
            let soft=roof.indices.map { i in
                let l=max(i-2,0),r=min(i+2,count-1)
                let average=roof[l...r].reduce(0,+)/CGFloat(r-l+1)
                return min(roof[i],average)
            }
            points=(-72..<(count+72)).map{ i in
                let edge=min(count-1,max(0,i))
                let y=soft[edge]+(CGFloat(abs(i-edge))*0.53-2.2)*step
                return CGPoint(x:bounds.minX+CGFloat(i)*step,y:y)
            }
            return
        }
        var result=[CGPoint]()
        for i in -72..<(count+72) {
            let edge=min(count-1,max(0,i))
            let base=roof[edge]+CGFloat(abs(i-edge))*step*0.78
            let distance=abs(i-summit)
            let peak=(distance+7)/15
            let height:CGFloat=peak==0 ? 5.3 : (peak%2==1 ? 3.7:2.8)
            let rise=max(0,height-CGFloat(abs(distance-peak*15))*0.81)
            let rock=CGFloat((i*i*11+abs(i)*7)%17)/22
            let y=base-(1.7+rise+rock)*step
            result.append(CGPoint(x:bounds.minX+CGFloat(i)*step,y:y))
        }
        points=result
    }
}

struct TrailProjection {
    let bounds:CGRect
    let scale:CGFloat
    let center:CGPoint
    let view:CGSize
    static func extent(_ paths:[Trail]) -> CGRect {
        var l=CGFloat.infinity,r = -CGFloat.infinity,t=CGFloat.infinity,b = -CGFloat.infinity
        for path in paths {
            for p in path.points {
                let x = CGFloat(p[0]), y = CGFloat(p[1])
                l=min(l,x); r=max(r,x); t=min(t,y); b=max(b,y)
            }
        }
        return CGRect(x:l,y:t,width:max(1,r-l),height:max(1,b-t))
    }
    init(_ map:SkiMap,size:CGSize,zoom:Double=1,pan:CGSize = .zero,extent:CGRect?=nil) {
        let box=extent ?? Self.extent(map.paths)
        let headroom=TrailRidge.unit(box)*(map.scenic ? 0.13 : map.hunterPanorama ? 0.125:0.165)
        bounds=CGRect(x:box.minX,y:box.minY-headroom,width:box.width,height:box.height+headroom)
        view = size
        scale = max(0.001,min((size.width-28)/bounds.width,(size.height-28)/bounds.height))*zoom
        let px = max(0, (bounds.width * scale - size.width)/2 + 20)
        let py = max(0, (bounds.height * scale - size.height)/2 + 20)
        center = CGPoint(x:size.width/2+min(px,max(-px,pan.width)),y:size.height/2+min(py,max(-py,pan.height)))
    }
    func point(_ p:[Int]) -> CGPoint {
        project(CGPoint(x:p[0],y:p[1]))
    }
    func project(_ p:CGPoint) -> CGPoint {
        CGPoint(x:(p.x-bounds.midX)*scale+center.x,y:(p.y-bounds.midY)*scale+center.y)
    }
    func summitBadge(_ lift:Trail) -> (label:String,rect:CGRect)? {
        guard lift.isLift,let end=lift.points.last else {return nil}
        let label:String
        switch lift.name {
        case "F Lift": label="F"
        case "Kaatskill Flyer": label="KF"
        default: return nil
        }
        let q=point(end),width:CGFloat=label=="F" ? 15:20
        return (label,CGRect(x:q.x-width/2,y:q.y-23,width:width,height:14))
    }
    func mapRect(_ screen:CGRect)->CGRect {
        CGRect(x:(screen.minX-center.x)/scale+bounds.midX,
               y:(screen.minY-center.y)/scale+bounds.midY,
               width:screen.width/scale,height:screen.height/scale)
    }
    func nearest(_ position:CGPoint,in map:SkiMap,radius:CGFloat=7,pathBounds:[CGRect]?=nil) -> Int? {
        if map.hunterPanorama {
            for (i,lift) in map.paths.enumerated() where lift.isLift {
                if let badge=summitBadge(lift),badge.rect.contains(position) {return i}
            }
        }
        let vicinity=mapRect(CGRect(origin:position,size:.zero).insetBy(dx:-radius,dy:-radius))
        var best=radius*radius
        var index:Int?
        for (i,trail) in map.paths.enumerated() {
            if let pathBounds, !pathBounds[i].intersects(vicinity) {continue}
            guard let first=trail.points.first else {continue}
            var a = point(first)
            for coord in trail.points.dropFirst() {
                let b = point(coord)
                let dx=b.x-a.x,dy=b.y-a.y
                let length=dx*dx+dy*dy
                let t=length>0 ? min(1,max(0,((position.x-a.x)*dx+(position.y-a.y)*dy)/length)):0
                let x=a.x+t*dx-position.x,y=a.y+t*dy-position.y
                let score=x*x+y*y+(trail.isLift ? 6:0)
                if score < best { best=score; index=i }
                a=b
            }
        }
        return index
    }
}

// Only documented trail reports with a recent source timestamp can supply today's status.
struct RunReport:Decodable,Sendable {
    let mountain:String
    let name:String
    let open,groomed:Bool?
    let last_observed_at:String?
    var observed:Date? {
        guard let text=last_observed_at else { return nil }
        let f=ISO8601DateFormatter()
        f.formatOptions=[.withInternetDateTime,.withFractionalSeconds]
        return f.date(from:text) ?? ISO8601DateFormatter().date(from:text)
    }
    static func key(_ s:String)->String {
        s.folding(options:[.diacriticInsensitive,.caseInsensitive],locale:Locale(identifier:"en_US_POSIX"))
            .components(separatedBy:CharacterSet.alphanumerics.inverted).filter{!$0.isEmpty}.joined(separator:" ")
    }
    // Some resorts, Hunter included, only update a few times a day. The map shows each report's time.
    static let maxAge:TimeInterval = 6*3600
    static func match(_ trail:Trail, rows:[RunReport],now:Date,resort:Resort)->RunReport? {
        guard !trail.isLift, !trail.name.isEmpty, TrailFeed.covers(resort.id) else {return nil}
        let normalized=key(trail.name)
        let matches=rows.filter{$0.mountain==resort.id && key($0.name)==normalized}
        guard !normalized.isEmpty, matches.count==1, let result=matches.first, let time=result.observed,
              time<=now,now.timeIntervalSince(time)<maxAge,resort.calendar.isDate(time,inSameDayAs:now) else {return nil}
        return result
    }
}

// What the Snowbar trail server returns.
struct TrailStatus:Sendable {
    let checked:Date
    let rows:[RunReport]
    private struct Payload:Decodable {
        struct Row:Decodable { let name:String; let open,groomed:Bool?; let last_observed_at:String? }
        let resort,checked_at:String
        let trails:[Row]
    }
    static func parse(_ data:Data,resort:Resort) throws -> TrailStatus {
        let f=ISO8601DateFormatter()
        f.formatOptions=[.withInternetDateTime,.withFractionalSeconds]
        guard TrailFeed.covers(resort.id),
              let body=try? JSONDecoder().decode(Payload.self,from:data),
              body.resort==resort.id,let checked=f.date(from:body.checked_at) else {throw FetchError.invalid}
        return TrailStatus(checked:checked,rows:body.trails.map {
            RunReport(mountain:resort.id,name:$0.name,open:$0.open,groomed:$0.groomed,last_observed_at:$0.last_observed_at)
        })
    }
}

private final class NoRedirects:NSObject,URLSessionTaskDelegate,Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
enum TrailFeed {
    // The trail server knows every built-in mountain by its catalog id.
    private static let mountains=Set(Resort.catalog.map(\.id))
    static func covers(_ id:String)->Bool { mountains.contains(id) }
    static let server:URL = {
        #if DEBUG
        if let text=ProcessInfo.processInfo.environment["SNOWBAR_TRAIL_SERVER"],let url=URL(string:text) {return url}
        #endif
        return URL(string:"https://trails.tasobuilds.com")!
    }()
    static func load(_ resort:Resort,transport:any Transport = TrailHTTPS()) async throws -> TrailStatus {
        guard covers(resort.id) else {throw FetchError.invalid}
        let response=try await transport.load(server.appending(path:"v1/trails/"+resort.id))
        guard response.status==200 else {throw FetchError.response(response.status)}
        return try TrailStatus.parse(response.data,resort:resort)
    }
}

// Sends no cookies, identifiers or keys. Only the mountain name is in the address.
struct TrailHTTPS:Transport {
    func load(_ url:URL) async throws -> Response {
        let config=URLSessionConfiguration.ephemeral
        config.urlCache=nil
        config.httpCookieStorage=nil
        config.timeoutIntervalForRequest=30
        let session=URLSession(configuration:config,delegate:NoRedirects(),delegateQueue:nil)
        defer { session.finishTasksAndInvalidate() }
        let (data,response)=try await session.data(from:url)
        guard let http=response as? HTTPURLResponse else {throw FetchError.invalid}
        return Response(data:data,status:http.statusCode)
    }
}

