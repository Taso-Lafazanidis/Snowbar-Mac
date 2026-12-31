import SwiftUI

struct Snowcat:View {
    var body:some View {
        Canvas { g,_ in
            var track=Path(roundedRect:CGRect(x:2,y:11,width:19,height:6),cornerRadius:3)
            for x in [5,10,15] { track.addEllipse(in:CGRect(x:x,y:12,width:3,height:3)) }
            g.fill(track,with:.foreground,style:FillStyle(eoFill:true))
            var cabin=Path()
            cabin.addLines([.init(x:3,y:10),.init(x:3,y:6),.init(x:9,y:6),.init(x:10,y:1),.init(x:17,y:1),.init(x:20,y:10)])
            cabin.closeSubpath()
            cabin.addLines([.init(x:11,y:7),.init(x:12,y:3),.init(x:16,y:3),.init(x:17,y:7)])
            cabin.closeSubpath()
            g.fill(cabin,with:.foreground,style:FillStyle(eoFill:true))
            var plow=Path()
            plow.addLines([.init(x:20,y:13),.init(x:23,y:13),.init(x:22,y:9),.init(x:24,y:16)])
            g.stroke(plow,with:.foreground,lineWidth:1.8)
        }.frame(width:25,height:18).accessibilityHidden(true)
    }
}

struct TrailCard:View {
    let model:Store
    let r:Resort
    let ink:Ink
    var focusMap:(()->Void)?=nil
    @State private var nearby:[SkiArea]=[]
    @State private var scenes:[MapScene]=[]
    @State private var section=0
    private var scene:MapScene? { scenes.indices.contains(section) ? scenes[section]:nil }
    @State private var area:SkiArea?
    @State private var loaded=false
    @State private var failed=false
    @ViewBuilder private var trailStatus:some View {
        if model.trails.enabled {
            Button("Refresh") { Task { await model.trails.update(r) } }
                .disabled(model.trails.loading.contains(r.id))
                .help("Checks for a newer report at most every five minutes.")
            if model.trails.loading.contains(r.id) { ProgressView().controlSize(.mini) }
            else { Text(model.trails.messages[r.id] ?? "Trail status").foregroundStyle(ink.muted) }
        } else {
            Button("Turn on trail status…") { model.settingsTab=3;model.settings?() }
                .buttonStyle(.plain).foregroundStyle(ink.accent)
        }
    }
    private var resortPage:URL? {
        return Resort.web(r.report)
    }
    private var pref:String { "trailArea."+r.id }
    var body:some View {
        VStack(alignment:.leading,spacing:9) {
            HStack {
                Label("Trail map",systemImage:"map").fontWeight(.semibold)
                Spacer()
                if let scene {
                    Text((scene.map.hunterPanorama ? "Hunter · ":"")+"\(scene.names.count) "+(r.id=="whistler" ? "mapped trail names":"named runs")).font(.caption).foregroundStyle(ink.muted)
                    if let focusMap {
                        Button(action:focusMap) { Image(systemName:"arrow.up.to.line").frame(width:20,height:20) }
                            .buttonStyle(.plain).help("Bring map into view").accessibilityLabel("Bring map into view")
                    }
                }
            }
            if !loaded { ProgressView().controlSize(.small) }
            else if nearby.isEmpty { Text("No mapped ski areas within 25 km.").foregroundStyle(ink.muted) }
            else if nearby.first?.resort != r.id {
                Picker("Nearby map",selection:$area) {
                    Text("Choose a ski area").tag(nil as SkiArea?)
                    ForEach(nearby) { a in
                        Text(a.name+" · "+String(format:"%.1f km",a.distance(r))).tag(Optional(a))
                    }
                }.onChange(of:area) { UserDefaults.standard.set(area?.id,forKey:pref) }
            }
            if let scene {
                if scenes.count>1 {
                    Picker("Mountain area",selection:$section) {
                        ForEach(scenes.indices,id:\.self) { i in Text(scenes[i].title).tag(i) }
                    }.labelsHidden().pickerStyle(.segmented).tint(ink.control).frame(maxWidth:.infinity)
                        .help("Choose a mountain area to explore its trails and lifts.")
                }
                TrailPlot(scene:scene,model:model,resort:r,ink:ink)
                    .id((area?.id ?? "")+scene.title)
                if let spec=r.epic,let link=Resort.web(spec.map) {
                    HStack {
                        Text("Illustrated · not to scale").foregroundStyle(ink.muted)
                        Spacer()
                        Link("Official map ↗",destination:link).foregroundStyle(ink.accent)
                    }.font(.caption)
                }
                if TrailFeed.covers(r.id) {
                    HStack {
                        if model.demo { Text("DEMO · Sample report").foregroundStyle(ink.caution) }
                        else {
                            trailStatus
                        }
                        Spacer(minLength:2)
                        if let url=resortPage { Link("Resort ↗",destination:url) }
                    }.font(.caption)
                    // Unstructured, so closing the map doesn't cancel a check and count as a failure.
                    .task(id:r.id+String(model.trails.enabled)) {
                        if !model.demo { Task { await model.trails.update(r) } }
                    }
                }
                VStack(alignment:.leading,spacing:3) {
                    Link("OpenSkiData / OpenSkiMap.org · © OpenStreetMap contributors",destination:URL(string:"https://openskidata.org/#license")!)
                    Link("ODbL · Skimap.org · Who’s On First · © Mapterhorn",destination:URL(string:"https://www.openstreetmap.org/copyright")!)
                }.font(.system(size:10)).foregroundStyle(ink.muted)
            } else if failed { Text("Offline trail map unavailable.").foregroundStyle(ink.caution) }
        }
        .padding(12).snowCard(ink)
        #if DEBUG
        .onChange(of:model.inspectView) {
            if model.demo,scenes.indices.contains(model.inspectView) {section=model.inspectView}
        }
        #endif
        .task(id:r.id) {
            let resort=r
            let matches=await Task.detached { TrailAtlas.shared.nearby(resort) }.value
            guard !Task.isCancelled else {return}
            nearby=matches
            area=matches.first{ $0.resort==r.id || $0.id==UserDefaults.standard.string(forKey:pref) }
            loaded=true
        }
        .task(id:area) {
            scenes=[];section=0;failed=false
            guard let entry=area else {return}
            let value=await Task.detached { () -> [MapScene] in
                guard let loaded=try? TrailAtlas.shared.load(entry) else { return [] }
                return MapScene.scenes(loaded,area:entry)
            }.value
            guard !Task.isCancelled else {return}
            failed=value.isEmpty;scenes=value
        }
    }
}

struct TrailPlot:View {
    let scene:MapScene
    private var map:SkiMap {scene.map}
    let model:Store
    let resort:Resort
    let ink:Ink
    @State private var zoom=1.0
    @State private var pan=CGSize.zero
    @GestureState private var drag=CGSize.zero
    @State private var hover:Int?
    @State private var pin:Int?
    @State private var cursor=CGPoint.zero
    @State private var expanded=false
    @State private var size=CGSize(width:338,height:214)
    private var selection:Int? { pin ?? hover }
    private var projection:TrailProjection {
        scene.projection(size:size,zoom:zoom,pan:CGSize(width:pan.width+drag.width,height:pan.height+drag.height))
    }
    func color(_ t:Trail)->Color {
        switch t.rating {
        case "Easier": Color(ink.dark ? 0x73DC9A:0x127853)
        case "Intermediate": Color(ink.dark ? 0x65B2FF:0x2866BF)
        case "Advanced": Color(ink.dark ? 0xDBD3F4:0x544381)
        case "Expert","Freeride": Color(ink.dark ? 0xFF9196:0xAB375A)
        default: ink.muted
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:8) {
            ZStack(alignment:.topLeading) {
                Canvas { ctx,sz in draw(&ctx,sz) }
                .frame(maxWidth:.infinity)
                .background(ink.base)
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let p):
                        guard pin == nil,drag == .zero else {return}
                        cursor=p; hover=scene.nearest(p,using:projection)
                    case .ended: hover=nil
                    }
                }
                .onTapGesture { p in
                    let i=scene.nearest(p,using:projection)
                    hover=nil
                    if let pin, let i, pin==i || map.paths[pin].sameRoute(as:map.paths[i]) {
                        self.pin=nil
                    } else {
                        pin=i
                    }
                }
                .simultaneousGesture(DragGesture(minimumDistance:4).updating($drag){event,state,_ in
                    if zoom>1 { state=event.translation }
                }.onEnded { event in
                    guard zoom>1 else {return}
                    let move=CGSize(width:pan.width+event.translation.width,height:pan.height+event.translation.height)
                    let v=scene.projection(size:size,zoom:zoom,pan:move)
                    pan=CGSize(width:v.center.x-size.width/2,height:v.center.y-size.height/2)
                    hover=nil
                })
                .accessibilityLabel("Trail map. Select a named trail using the menu below.")
                .background(GeometryReader { proxy in
                    Color.clear.onAppear{size=proxy.size}.onChange(of:proxy.size){size=proxy.size}
                })
                if let i=selection,drag == .zero {
                    let trail=map.paths[i]
                    let pt=pin == nil ? cursor:projection.point(trail.points[trail.points.count/2])
                    popover(trail)
                        .position(x:min(max(133,pt.x),size.width-133),y:min(size.height-89,max(89,pt.y+(pt.y>size.height/2 ? -64:64))))
                        .allowsHitTesting(false)
                }
            }.frame(height:expanded ? 347:214).clipShape(RoundedRectangle(cornerRadius:8))
            HStack(spacing:7) {
                Menu {
                    Button("Show all runs"){reset()}
                    ForEach(scene.names,id:\.self) { name in Button(name) { choose(name) } }
                } label: {
                    Text(pin.map{map.paths[$0].title} ?? "Find a trail").lineLimit(1)
                }.menuStyle(.borderlessButton).frame(maxWidth:.infinity)
                .tint(ink.accent)
                control("minus.magnifyingglass","Zoom out"){magnify(1/1.55)}.disabled(zoom<=1)
                control("plus.magnifyingglass","Zoom in"){magnify(1.55)}.disabled(zoom>=8)
                control("scope","Reset map"){reset()}
                control(expanded ? "arrow.down.right.and.arrow.up.left":"arrow.up.left.and.arrow.down.right","Resize map"){expanded.toggle()}
            }
            HStack(spacing:10) {
                key("● Easy","easy")
                key("■ Intermediate","intermediate")
                key("◆ Advanced","advanced")
                key("◆◆ Expert","expert")
            }.font(.system(size:10,weight:.medium))
            Text(pin != nil ? "Click the run again to unpin · dashed lines are lifts" : "Hover for details · click to pin · zoom and drag to pan")
                .font(.system(size:11)).foregroundStyle(ink.muted)
        }
        #if DEBUG
        .onAppear {
            if model.demo,model.previewTrail,let name=scene.names.first(where:{$0=="Belt Parkway"}) ?? scene.names.first {
                model.trails.preview(resort,name:name)
                pin=map.paths.firstIndex{!$0.isLift && $0.name==name}
            }
        }
        #endif
    }
    private func key(_ title:String,_ grade:String)->some View {
        Text(title).foregroundStyle(color(Trail(name:"",grade:grade,area:false,points:[])))
    }
    private func control(_ icon:String,_ label:String,_ action:@escaping () -> Void)->some View {
        Button(action:action){ Image(systemName:icon).frame(width:24,height:23).contentShape(Rectangle()) }
            .buttonStyle(.plain).foregroundStyle(ink.accent).accessibilityLabel(label).help(label)
    }
    private func reset() { pin=nil;hover=nil;pan = .zero;zoom=1 }
    private func magnify(_ factor:Double) {
        let old=projection
        let z=min(8,max(1,zoom*factor))
        let ratio=z/zoom
        pan = z==1 ? .zero : CGSize(width:(old.center.x-size.width/2)*ratio,height:(old.center.y-size.height/2)*ratio)
        zoom=z;hover=nil
        if let i=pin { focus(i) }
    }
    private func focus(_ i:Int) {
        let path=map.paths[i]
        let pt=scene.projection(size:size,zoom:zoom).point(path.points[path.points.count/2])
        pan=CGSize(width:size.width/2-pt.x,height:size.height/2-pt.y)
    }
    private func choose(_ name:String) {
        guard let i=map.paths.firstIndex(where:{$0.name==name && !$0.isLift}) else {return}
        hover=nil;pin=i;zoom=max(2,zoom);focus(i)
    }
    @ViewBuilder func popover(_ trail:Trail)->some View {
        card(trail)
    }
    private func heading(_ trail:Trail,_ status:String)->some View {
        VStack(alignment:.leading,spacing:4) {
            HStack(spacing:4) {
                if pin != nil { Image(systemName:"pin.fill").font(.caption2) }
                Text(trail.title).font(.system(size:12,weight:.bold)).lineLimit(1).minimumScaleFactor(0.75)
            }
            HStack(spacing:6) {
                Text(trail.rating).foregroundStyle(color(trail))
                Text("·")
                Text(status)
            }.font(.system(size:11,weight:.medium))
        }
    }
    private func grooming(_ groomed:Bool?)->some View {
        HStack(spacing:5) {
            Snowcat().foregroundStyle(groomed == true ? ink.accent:ink.muted)
            Text(groomed.map{$0 ? "Groomed":"Ungroomed"} ?? "Grooming unknown")
        }.font(.system(size:11))
    }
    private func card(_ trail:Trail)->some View {
        let report = RunReport.match(trail,rows:model.trails.reports[resort.id] ?? [],now:max(model.now,Date()),resort:resort)
        let source = model.demo ? "DEMO" : "Reported"
        return VStack(alignment:.leading,spacing:4) {
            heading(trail,report?.open.map{$0 ? "Open":"Closed"} ?? "Status unknown")
            if !trail.isLift { grooming(report?.groomed) }
            if let time=report?.observed { Text(source+" · "+time.local("h:mm a z",resort)).font(.system(size:10)).foregroundStyle(ink.muted) }
        }.padding(9).frame(width:198,alignment:.leading).background(ink.tile,in:RoundedRectangle(cornerRadius:9))
    }
    // The sky stays fixed. The foreground ridge and its shaded faces use
    // the exact zoom, pan and scale used to draw and hit-test the trails.
    func landscape(_ g:inout GraphicsContext,_ sz:CGSize,_ projection:TrailProjection) {
        let w=sz.width,h=sz.height
        let dark=ink.dark
        func tone(_ night:Int,_ day:Int)->Color { Color(dark ? night:day) }
        func fade(_ a:Color,_ b:Color,from:CGFloat,to:CGFloat)->GraphicsContext.Shading {
            .linearGradient(Gradient(colors:[a,b]),startPoint:CGPoint(x:0,y:from),endPoint:CGPoint(x:0,y:to))
        }
        g.fill(Path(CGRect(origin:.zero,size:sz)),with:fade(tone(0x101F2C,0xADCEEB),tone(0x657A8D,0xF4FAFF),from:0,to:h*0.76))
        let layers:[[(Double,Double)]]=[
            [(0,0.38),(0.06,0.32),(0.09,0.34),(0.17,0.23),(0.2,0.27),(0.22,0.26),(0.34,0.43),(0.42,0.34),(0.57,0.49),(0.7,0.37),(0.8,0.29),(0.84,0.31),(0.9,0.22),(1,0.36)],
            [(0,0.46),(0.05,0.42),(0.09,0.46),(0.17,0.39),(0.24,0.5),(0.27,0.49),(0.51,0.73),(0.69,0.56),(0.8,0.46),(0.87,0.51),(0.97,0.36),(1,0.4)]
        ]
        for (i,layer) in layers.enumerated() {
            var path=Path()
            if map.hunterPanorama || map.scenic {
                // The surrounding Catskill ridges sit below the ski summit.
                let y=h*(i==0 ? 0.40:0.54)
                path.move(to:CGPoint(x:0,y:y))
                for k in 0...100 {
                    let t=Double(k)/100
                    let wave=sin(11*t+Double(i)*3)*0.041+cos(22*t+Double(i))*0.023+sin(44*t)*0.01
                    path.addLine(to:CGPoint(x:w*t,y:y+h*wave))
                }
            } else {
                path.addLines(layer.map{CGPoint(x:$0.0*w,y:$0.1*h)})
            }
            path.addLine(to:CGPoint(x:w,y:h))
            path.addLine(to:CGPoint(x:0,y:h))
            path.closeSubpath()
            g.fill(path,with:.color(i==0 ? tone(0x364755,0xA1BED8) : tone(0x2A3946,0x88A9C9)))
        }
        let line=scene.ridge.points.map(projection.project)
        guard line.count>1,let first=line.first,let last=line.last else { return }
        let step=line[1].x-first.x
        let top=line.map(\.y).min() ?? 0
        var face=Path()
        face.addLines(line)
        var mountain=face
        mountain.addLine(to:CGPoint(x:last.x,y:max(last.y,h)+step*10))
        mountain.addLine(to:CGPoint(x:first.x,y:max(first.y,h)+step*10))
        mountain.closeSubpath()
        g.fill(mountain,with:fade(tone(0x465967,0xEEF6FF),tone(0x1B262C,0xB2CBE1),from:top,to:top+step*58))
        var shade=g
        shade.clip(to:mountain)
        var i=0
        while i<line.count-1 {
            let span=2+((i*7+i*i*3)%5)
            let j=min(line.count-1,i+span)
            defer { i=j }
            let p=line[i],q=line[j]
            guard p.x < w+step*12,q.x > -step*12,min(p.y,q.y)<h else {continue}
            let lit=p.y>q.y
            let reach=CGFloat(9+(i*17)%20)*step
            let lean=CGFloat(3+(i*7)%9)*step
            let tip=CGPoint(x:p.x+(lit ? -lean:lean),y:p.y+reach)
            var facet=Path()
            facet.addLines(Array(line[i...j]))
            facet.addLine(to:tip)
            facet.closeSubpath()
            let snow=tone(0xD4E5EE,0xFFFFFF)
            let shadow=tone(0x0C171E,0x648DBA)
            let hue=lit ? snow:shadow
            shade.fill(facet,with:fade(hue.opacity(lit ? 0.18:0.35),hue.opacity(0),from:p.y,to:tip.y))
        }
        // Broken snow edge along the crest.
        for i in stride(from:0,to:line.count-1,by:2) {
            let j=min(line.count-1,i+2)
            let p=line[i],q=line[j]
            guard p.x < w+step*4,q.x > -step*4,min(p.y,q.y)<h else {continue}
            let lit=p.y>q.y
            let depth=map.hunterPanorama || map.scenic ? 0.72:CGFloat(15+(i*11)%29)/10
            var cap=Path()
            cap.addLines(Array(line[i...j]))
            cap.addLine(to:CGPoint(x:q.x-step*0.35,y:q.y+step*1.1))
            cap.addLine(to:CGPoint(x:p.x+step*0.58,y:p.y+step*0.86))
            cap.addLine(to:CGPoint(x:p.x-step*depth*0.52,y:p.y+step*depth))
            cap.closeSubpath()
            shade.fill(cap,with:.color(tone(0xD4E5EE,0xFFFFFF).opacity(lit ? 0.66:0.32)))
        }
        // A low tree line fades into the edges of the map.
        let foot=projection.project(CGPoint(x:0,y:projection.bounds.maxY)).y
        if foot-step*9 < h {
            var trees=Path()
            for k in -155...155 {
                let x=projection.center.x+CGFloat(k)*step*0.85
                guard x > -step*3,x < w+step*3 else { continue }
                let edge=abs(x-projection.center.x)/step
                let y=foot+step*(2.4-max(0,edge-22)*0.26+sin(CGFloat(k)/7)*0.5)
                let height=step*CGFloat(13+(k*k*3+abs(k)*17)%24)/10
                let half=height*0.29
                trees.move(to:CGPoint(x:x-half,y:y))
                for tier in 0...2 {
                    let ratio=1-CGFloat(tier)*0.21
                    let base=y-CGFloat(tier)*height*0.24
                    trees.addLine(to:CGPoint(x:x-half*ratio,y:base))
                    trees.addLine(to:CGPoint(x:x-half*ratio*0.43,y:base-height*0.28))
                }
                trees.addLine(to:CGPoint(x:x,y:y-height))
                for tier in (0...2).reversed() {
                    let ratio=1-CGFloat(tier)*0.21
                    let base=y-CGFloat(tier)*height*0.24
                    trees.addLine(to:CGPoint(x:x+half*ratio*0.43,y:base-height*0.28))
                    trees.addLine(to:CGPoint(x:x+half*ratio,y:base))
                }
                trees.addLine(to:CGPoint(x:x+step,y:y+step*15))
                trees.addLine(to:CGPoint(x:x-step,y:y+step*15))
                trees.closeSubpath()
            }
            shade.fill(trees,with:.color(tone(0x0D171C,0x7497B8).opacity(0.53)))
        }
        g.stroke(face,with:.color(tone(0xD2E4EC,0xFFFFFF).opacity(0.7)),lineWidth:0.85)
    }
    func draw(_ g:inout GraphicsContext,_ sz:CGSize) {
        let project=projection
        let highlight=selection.map{map.paths[$0]}
        landscape(&g,sz,project)
        let visible=project.mapRect(CGRect(origin:.zero,size:sz).insetBy(dx:-5,dy:-5))
        var selected=[Path]()
        for (i,t) in map.paths.enumerated() {
            guard scene.pathBounds[i].intersects(visible) else {continue}
            let active = selection == i || highlight.map{t.sameRoute(as:$0)} == true
            var p=Path()
            p.addLines(t.points.map(project.point))
            if active {selected.append(p);continue}
            let opacity:Double=highlight==nil ? 1:0.6
            if t.isLift {
                g.stroke(p,with:.color(ink.muted.opacity(opacity*0.85)),style:StrokeStyle(lineWidth:1.1,dash:[3,3]))
                for end in [t.points.first!,t.points.last!] {
                    let q=project.point(end)
                    g.fill(Path(ellipseIn:CGRect(x:q.x-2,y:q.y-2,width:4,height:4)),with:.color(ink.muted))
                }
            } else {
                let density=map.scenic ? min(1,Double(map.paths.count)/240):0
                let width=min(3,1.7+zoom*0.25-density*0.76/max(zoom,1))
                if t.area {g.fill(p,with:.color(color(t).opacity(0.16)))}
                g.stroke(p,with:.color((ink.dark ? Color(0x101A21):ink.base).opacity(opacity*0.7)),style:StrokeStyle(lineWidth:width+max(0.35,1.6-density*1.25),lineCap:.round,lineJoin:.round))
                g.stroke(p,with:.color(color(t).opacity(opacity)),style:StrokeStyle(lineWidth:width,lineCap:.round,lineJoin:.round))
            }
        }
        for p in selected {
            g.stroke(p,with:.color(ink.base),style:StrokeStyle(lineWidth:6,lineCap:.round,lineJoin:.round))
            g.stroke(p,with:.color(ink.dark ? Color(0xFFD283):Color(0xAF5300)),style:StrokeStyle(lineWidth:3.4,lineCap:.round,lineJoin:.round))
        }
        if map.hunterPanorama {
            for lift in map.paths where lift.isLift {
                guard let terminal=lift.points.last,let marker=project.summitBadge(lift) else {continue}
                let q=project.point(terminal)
                let label=marker.label
                let lit=highlight?.name==lift.name
                let tint=lit ? (ink.dark ? Color(0xFFD283):Color(0xAF5300)):ink.main
                let pin=CGPoint(x:marker.rect.midX,y:marker.rect.midY)
                var stem=Path()
                stem.move(to:pin)
                stem.addLine(to:q)
                g.stroke(stem,with:.color(tint),lineWidth:1)
                g.fill(Path(ellipseIn:CGRect(x:q.x-2.2,y:q.y-2.2,width:4.4,height:4.4)),with:.color(tint))
                let badge=Path(roundedRect:marker.rect,cornerRadius:4)
                g.fill(badge,with:.color(ink.tile))
                g.stroke(badge,with:.color(tint.opacity(0.77)),lineWidth:0.8)
                g.draw(Text(label).font(.system(size:9.5,weight:.bold)).foregroundColor(tint),at:pin)
            }
            return
        }
        if map.scenic {
            // Mark a few resort-specific upper lift stations on the illustration.
            var occupied=[CGRect]()
            for i in map.markers where selection == nil || selection == i {
                let lift=map.paths[i]
                guard let high=lift.points.max(by:{$0[2]<$1[2]}) else {continue}
                let q=project.point(high)
                guard CGRect(origin:.zero,size:sz).contains(q) else {continue}
                let title=Int(lift.name) != nil ? "Chair "+lift.name : (lift.name.split(separator:"(").first.map(String.init) ?? lift.name)
                let short=resort.id=="whistler" ? (lift.name=="Peak Express" ? "Whistler":"Blackcomb") : title.replacingOccurrences(of:" Express",with:"").replacingOccurrences(of:" Quad",with:"")
                    .replacingOccurrences(of:" Hi-Speed",with:"").replacingOccurrences(of:" Six-Pack",with:"")
                    .replacingOccurrences(of:" Lift",with:"").trimmingCharacters(in:.whitespaces)
                let label=g.resolve(Text(short).font(.system(size:9,weight:.semibold)).foregroundColor(ink.main))
                let width=label.measure(in:CGSize(width:400,height:20)).width+10
                let x=min(max(width/2+3,q.x),sz.width-width/2-3)
                let rect=CGRect(x:x-width/2,y:max(3,q.y-24),width:width,height:14)
                guard width<130,!occupied.contains(where:{$0.intersects(rect)}) else {continue}
                occupied.append(rect.insetBy(dx:-3,dy:-1))
                var stem=Path()
                stem.move(to:CGPoint(x:x,y:rect.maxY))
                stem.addLine(to:q)
                g.stroke(stem,with:.color(ink.main),lineWidth:0.85)
                g.fill(Path(ellipseIn:CGRect(x:q.x-2,y:q.y-2,width:4,height:4)),with:.color(ink.main))
                let tag=Path(roundedRect:rect,cornerRadius:4)
                g.fill(tag,with:.color(ink.tile.opacity(0.95)))
                g.stroke(tag,with:.color(ink.muted.opacity(0.7)),lineWidth:0.65)
                g.draw(label,at:CGPoint(x:x,y:rect.midY))
            }
            return
        }
        let c=CGPoint(x:sz.width-17,y:18)
        g.fill(Path(ellipseIn:CGRect(x:c.x-13,y:c.y-13,width:26,height:26)),with:.color(ink.tile.opacity(0.94)))
        g.draw(Text("N").font(.system(size:9,weight:.bold)).foregroundColor(ink.muted),at:c)
        let a=CGFloat(map.north)
        var needle=Path()
        needle.move(to:CGPoint(x:c.x+sin(a)*7,y:c.y-cos(a)*7))
        needle.addLine(to:CGPoint(x:c.x+sin(a)*12,y:c.y-cos(a)*12))
        g.stroke(needle,with:.color(ink.accent),lineWidth:2.5)
    }
}
