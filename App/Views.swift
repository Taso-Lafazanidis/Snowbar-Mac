import SwiftUI
import AppKit

extension Color {
    init(_ hex:Int) { self.init(.sRGB,red:Double(hex >> 16)/255,green:Double(hex >> 8 & 255)/255,blue:Double(hex & 255)/255,opacity:1) }
}
struct Ink:Equatable {
    let dark:Bool
    let contrast:Bool
    var base:Color { Color(dark ? 0x242526:0xF3F6FB) }
    var background:LinearGradient {
        let stops:[Gradient.Stop] = dark ? [
            .init(color:Color(0x122131),location:0),
            .init(color:Color(0x192129),location:0.27),
            .init(color:Color(0x232527),location:0.62),
            .init(color:Color(0x252525),location:1)
        ] : [.init(color:base,location:0),.init(color:base,location:1)]
        return LinearGradient(stops:stops,startPoint:.top,endPoint:.bottom)
    }
    var tile:Color { Color(dark ? 0x37393B:0xFFFFFF) }
    var main:Color { Color(dark ? 0xF0F0F1:0x18233F) }
    var muted:Color { contrast ? main:Color(dark ? 0xB9BCBF:0x505D76) }
    // Use a lighter blue for small text than for filled controls.
    var accent:Color { Color(dark ? (contrast ? 0xAAD8FF:0x70B9FF):0x234FAF) }
    var control:Color { dark && !contrast ? Color(0x1681FF):accent }
    var selected:Color { dark ? Color(0x264568):accent.opacity(0.16) }
    var inactive:Color { dark ? Color(0x2D363E):tile }
    var line:Color { dark ? Color.white.opacity(contrast ? 0.32:0.105):.clear }
    var caution:Color { Color(dark ? 0xF4B765:0x884504) }
}

extension View {
    func snowCard(_ ink:Ink, radius:CGFloat=11) -> some View {
        let shape=RoundedRectangle(cornerRadius:radius)
        return background(ink.dark ? Color.white.opacity(0.095):ink.tile,in:shape)
            .overlay(shape.strokeBorder(ink.line,lineWidth:1).allowsHitTesting(false))
    }
}

struct Alps:View {
    let dark:Bool
    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            func ridge(_ points:[(Double,Double)],_ color:Int) {
                var p = Path()
                for (i,xy) in points.enumerated() {
                    let pt = CGPoint(x:xy.0*w,y:xy.1*h)
                    if i == 0 { p.move(to:pt) } else { p.addLine(to:pt) }
                }
                p.closeSubpath()
                ctx.fill(p,with:.color(Color(color)))
            }
            ctx.fill(Path(CGRect(origin:.zero,size:size)),with:.color(Color(dark ? 0x152839:0x20345D)))
            for (x,y) in [(0.08,0.31),(0.2,0.46),(0.52,0.21),(0.88,0.26),(0.93,0.5),(0.62,0.38),(0.39,0.65),(0.25,0.2)] {
                ctx.fill(Path(ellipseIn:CGRect(x:x*w,y:y*h,width:1.7,height:1.7)),with:.color(Color(dark ? 0xC4D8EA:0xB9CCFC)))
            }
            ctx.fill(Path(ellipseIn:CGRect(x:0.77*w,y:h*0.14,width:h*0.27,height:h*0.27)),with:.color(Color(0xFFE0AB)))
            ridge([(0,0.78),(0.19,0.58),(0.36,0.8),(0.49,0.51),(0.56,0.57),(0.68,0.26),(0.83,0.7),(0.92,0.47),(1,0.64),(1,1),(0,1)],dark ? 0x507694:0x6287CC)
            ridge([(0.43,0.89),(0.68,0.26),(0.61,0.66),(0.68,0.59),(0.62,0.87)],dark ? 0xA1C5DF:0xAACBFF)
            ridge([(0.68,0.26),(0.75,0.47),(0.71,0.43),(0.72,0.51),(0.67,0.39),(0.64,0.48),(0.645,0.42),(0.59,0.56)],0xF5FAFF)
            ridge([(0,0.68),(0.18,0.86),(0.38,0.73),(0.53,0.9),(0.77,0.45),(0.83,0.64),(0.89,0.6),(1,0.82),(1,1),(0,1)],dark ? 0x344E64:0x35558C)
            ridge([(0.77,0.45),(0.83,0.64),(0.78,0.59),(0.76,0.7),(0.77,0.55),(0.69,0.65)],dark ? 0xBDD6E6:0xB4D4FF)
            ridge([(0,0.85),(0.25,0.73),(0.5,0.95),(0.72,0.81),(0.82,0.87),(1,0.64),(1,1),(0,1)],dark ? 0x1D2D39:0x182A4C)
        }.accessibilityHidden(true)
    }
}

// Keep the wheel handling local to the favorites strip. The forecast and
// any other scroll views continue to receive their usual vertical events.
final class FavoriteScrollView:NSScrollView {
    var selectedID,homeID:String?
    var resortIDs=[String]()
    var revealSelection=false
    var lastOpen=0

    override func scrollWheel(with event:NSEvent) {
        let dx=event.scrollingDeltaX, dy=event.scrollingDeltaY
        let delta=abs(dx)>abs(dy) ? dx:dy
        guard let documentView, documentView.frame.width>contentSize.width else {return}
        // Trackpads report points. A mouse reports lines per wheel step.
        let distance=event.hasPreciseScrollingDeltas ? delta:delta*38
        let x=min(documentView.frame.width-contentSize.width,max(0,contentView.bounds.minX-distance))
        contentView.scroll(to:NSPoint(x:x,y:0))
        reflectScrolledClipView(contentView)
    }

    override func layout() {
        super.layout()
        guard revealSelection, contentSize.width>0, let documentView,
              let index=resortIDs.firstIndex(where:{$0==selectedID}),
              documentView.subviews.indices.contains(index) else {return}
        revealSelection=false
        documentView.scrollToVisible(documentView.subviews[index].frame)
    }
}

private struct FavoriteButton:View {
    let resort:Resort
    let home,active:Bool
    let ink:Ink
    let select:()->Void

    var body:some View {
        Button(action:select) {
            HStack(spacing:5) {
                if home { Image(systemName:"star.fill").foregroundStyle(active ? ink.accent:ink.muted).font(.caption2).accessibilityLabel("Home") }
                Text(resort.name).lineLimit(1)
            }.font(.system(size:13,weight:.medium)).padding(.horizontal,10).frame(height:28)
            .background(active ? ink.selected:ink.inactive,in:Capsule())
            .overlay(Capsule().strokeBorder(ink.line).allowsHitTesting(false))
            .foregroundStyle(active ? (ink.dark ? ink.main:ink.accent) : ink.muted)
        }.buttonStyle(.plain).fixedSize().accessibilityAddTraits(active ? .isSelected:[])
    }
}

private struct FavoriteStrip:NSViewRepresentable {
    let resorts:[Resort]
    let selected,home:String?
    let comparing:Bool
    let openCount:Int
    let ink:Ink
    let select:(Resort)->Void

    func makeNSView(context:Context)->FavoriteScrollView {
        let scroll=FavoriteScrollView()
        scroll.drawsBackground=false
        scroll.documentView=NSView()
        scroll.setAccessibilityLabel("Favorite resorts")
        return scroll
    }

    func updateNSView(_ scroll:FavoriteScrollView,context:Context) {
        guard let row=scroll.documentView else {return}
        let ids=resorts.map(\.id)
        let changed=scroll.resortIDs != ids || scroll.homeID != home
        if changed {
            row.subviews=[]
            scroll.resortIDs=ids
            scroll.homeID=home
        }
        var x:CGFloat=0
        for (i,r) in resorts.enumerated() {
            let button=FavoriteButton(resort:r,home:r.id==home,active:r.id==selected && !comparing,ink:ink) { select(r) }
            let host:NSHostingView<FavoriteButton>
            if !changed, let existing=row.subviews[i] as? NSHostingView<FavoriteButton> {
                host=existing
                let old=host.rootView
                if old.resort != r || old.home != button.home || old.active != button.active || old.ink != ink {
                    host.rootView=button
                }
            } else {
                host=NSHostingView(rootView:button)
                row.addSubview(host)
            }
            let width=changed || host.frame.width==0 ? ceil(host.fittingSize.width):host.frame.width
            host.frame=NSRect(x:x,y:0,width:width,height:28)
            x+=width+5
        }
        row.setFrameSize(NSSize(width:max(0,x-5),height:28))
        if changed || selected != scroll.selectedID || openCount != scroll.lastOpen {
            scroll.lastOpen=openCount
            scroll.selectedID=selected
            scroll.revealSelection=true
            scroll.needsLayout=true
        }
    }
}

struct Dashboard:View {
    @Bindable var model:Store
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var search = ""
    @State private var epicOnly=false
    @State private var expanded = false
    @State private var sources = false
    var ink:Ink { Ink(dark:(model.options.theme.scheme ?? scheme) == .dark,contrast:contrast == .increased) }
    var body:some View {
        VStack(spacing:0) {
            HStack(spacing:9) {
                Image(systemName:"snowflake").foregroundStyle(ink.dark ? ink.main:ink.accent).font(.system(size:17,weight:.semibold))
                Text("Snowbar").font(.system(size:16,weight:.bold))
                if model.demo { Text("DEMO").foregroundStyle(ink.caution).bold() }
                Spacer()
                if model.favorites.count>1 {
                    tool("rectangle.split.3x1", "Compare favorites") { model.compare.toggle() }
                }
                if model.refreshing { ProgressView().controlSize(.small).frame(width:26) }
                else if model.resort != nil { tool("arrow.clockwise",model.compare ? "Refresh summit forecasts":"Refresh") { model.reload() }.keyboardShortcut("r") }
                tool("gearshape","Settings") { model.settings?() }.keyboardShortcut(",")
                Menu {
                    Button("About Snowbar") { NSApp.orderFrontStandardAboutPanel(nil) }
                    Button("Quit Snowbar") { NSApp.terminate(nil) }.keyboardShortcut("q")
                } label:{ Image(systemName:"ellipsis.circle").frame(width:20,height:26) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("More").accessibilityLabel("More")
            }.padding(.horizontal,16).frame(height:46)
            Divider()
            if model.favorites.isEmpty { welcome }
            else {
                HStack(spacing:6) {
                    FavoriteStrip(resorts:model.favorites,selected:model.resort?.id,home:model.home?.id,
                                  comparing:model.compare,openCount:model.openCount,ink:ink,select:model.select)
                        .frame(maxWidth:.infinity).frame(height:28)
                    tool("plus.circle","Manage resorts") { model.manageResorts() }
                }.padding(.horizontal,14).padding(.vertical,9)
                ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment:.leading,spacing:12) {
                        if model.compare { comparison }
                        else if let resort = model.resort { detail(resort,proxy:proxy) }
                    }.padding(.horizontal,15).padding(.bottom,12).frame(maxWidth:.infinity,alignment:.leading)
                }.id(model.compare ? "compare":model.currentKey)
                #if DEBUG
                .onChange(of:model.inspectMap) {
                    if model.inspectMap, let r=model.resort { proxy.scrollTo("trails-"+r.id,anchor:.top) }
                    else { proxy.scrollTo("preview-top",anchor:.top) }
                }
                #endif
                }
                Divider()
                HStack {
                    Link("Open-Meteo",destination:URL(string:"https://open-meteo.com/")!)
                    if let snap = model.snapshot, !model.compare {
                        let age = max(0,Int(model.now.timeIntervalSince(snap.fetched)/60))
                        Text(age == 0 ? "· just fetched":"· fetched \(age)m ago").foregroundStyle(ink.muted)
                    }
                    Spacer()
                    Button("Sources") { sources.toggle() }.buttonStyle(.plain).foregroundStyle(ink.accent)
                }.font(.system(size:12)).padding(.horizontal,16).frame(height:34)
                .popover(isPresented:$sources,arrowEdge:.top) { provenance }
            }
        }.font(.system(size:13)).foregroundStyle(ink.main).tint(ink.accent)
        .frame(maxWidth:.infinity,maxHeight:.infinity).background(ink.background)
        .clipShape(RoundedRectangle(cornerRadius:16)).overlay(RoundedRectangle(cornerRadius:16).strokeBorder(ink.dark ? ink.line:ink.muted.opacity(0.23)))
        .environment(\.colorScheme,model.options.theme.scheme ?? scheme)
    }
    func tool(_ symbol:String,_ label:String,_ action:@escaping ()->Void) -> some View {
        Button(action:action) { Image(systemName:symbol).font(.system(size:15,weight:.medium)).frame(width:26,height:28).contentShape(Rectangle()) }
            .buttonStyle(.plain).foregroundStyle(ink.dark ? ink.muted:ink.main).help(label).accessibilityLabel(label)
    }
    var welcome:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:13) {
                Alps(dark:ink.dark).frame(height:130).clipShape(RoundedRectangle(cornerRadius:12))
                Text("Choose your home mountain").font(.system(size:21,weight:.bold))
                Text("See summit and base forecasts from your menu bar. Add other favorites anytime in Settings.").foregroundStyle(ink.muted).fixedSize(horizontal:false,vertical:true)
                HStack {
                    Image(systemName:"magnifyingglass")
                    TextField("Search resorts or states",text:$search).textFieldStyle(.plain)
                    Toggle("Epic Pass",isOn:$epicOnly).toggleStyle(.button).help("Show 37 US resorts and Whistler Blackcomb in Canada")
                }.padding(10).snowCard(ink,radius:9)
                VStack(spacing:0) {
                    let matches=model.catalog.filter { $0.matches(search,epicOnly:epicOnly) }
                    if matches.isEmpty {
                        Text("No resorts found").foregroundStyle(ink.muted).padding(14)
                    }
                    ForEach(matches) { r in
                        Button { model.add(r); model.pin?() } label:{
                            HStack(spacing:12) {
                                Image(systemName:"mountain.2.fill").foregroundStyle(ink.accent).frame(width:25)
                                VStack(alignment:.leading,spacing:2) {
                                    Text(r.name).fontWeight(.semibold)
                                    Text(r.region+"  ·  "+model.units.elevation(r.summit)).font(.caption).foregroundStyle(ink.muted)
                                }
                                Spacer()
                                if r.epic != nil { Text(r.id=="telluride" ? "Partner":"Epic").font(.caption).foregroundStyle(ink.accent) }
                                Image(systemName:"chevron.right").foregroundStyle(ink.muted)
                            }.padding(.horizontal,12).frame(height:51).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }.snowCard(ink,radius:12)
                Button { model.manageResorts() } label:{ Label("Add a custom mountain",systemImage:"plus.circle").foregroundStyle(ink.accent) }.buttonStyle(.plain)
                Text("Forecasts by Open-Meteo · No location access required").font(.caption).foregroundStyle(ink.muted)
            }.padding(16)
        }
    }
    @ViewBuilder func detail(_ r:Resort,proxy:ScrollViewProxy) -> some View {
        let u = model.units
        HStack {
            VStack(alignment:.leading,spacing:3) {
                Text(r.name).font(.system(size:20,weight:.bold)).lineLimit(2)
                Text(r.region+" · "+u.elevation(r.elevation(model.top))).foregroundStyle(ink.muted).font(.caption)
            }
            Spacer()
            Picker("Elevation",selection:$model.top) { Text("Summit").tag(true); Text("Base").tag(false) }
                .pickerStyle(.segmented).tint(ink.control).labelsHidden().frame(width:132).onChange(of:model.top){ model.refreshDue() }
        }
        #if DEBUG
        .id("preview-top")
        #endif
        if let error = model.forecastError(for:model.currentKey) {
            Label(error + (model.snapshot == nil ? "":" · cached"),systemImage:"exclamationmark.triangle").foregroundStyle(ink.caution)
        }
        if model.cacheError { Text("Couldn’t save offline copy").foregroundStyle(ink.caution) }
        if let f = model.snapshot {
            if f.stale(at:model.now) { Label("Stale forecast · check fetch time",systemImage:"clock.badge.exclamationmark").foregroundStyle(ink.caution) }
            Weather(f:f,now:model.now,u:u,ink:ink,expanded:$expanded)
        } else if model.forecastError(for:model.currentKey) != nil {
            VStack(spacing:12) {
                Image(systemName:"cloud.slash").font(.title)
                Text("No cached forecast for this elevation.")
                if model.refreshing {
                    ProgressView("Refreshing…").controlSize(.small)
                } else if let retry=model.retryDate(for:model.currentKey) {
                    Text("Automatic retry after "+retry.local("h:mm:ss a z",r)).font(.caption).foregroundStyle(ink.muted)
                } else {
                    Button("Retry") { model.reload() }
                }
            }.frame(maxWidth:.infinity).padding(.vertical,30).snowCard(ink,radius:10)
        } else {
            ProgressView("Loading forecast…").controlSize(.small).frame(maxWidth:.infinity,minHeight:120)
        }
        AccuracyCard(r:r,record:model.snapshots[Forecast.key(r,true)]?.verification,note:model.checkNotes[r.id],u:u,ink:ink).id("accuracy-"+r.id)
        TrailCard(model:model,r:r,ink:ink,focusMap:{proxy.scrollTo("trails-"+r.id,anchor:.top)})
            .id("trails-"+r.id)
        if r.report != nil || r.camera != nil {
            VStack(alignment:.leading,spacing:7) {
                Text("Resort report").fontWeight(.semibold)
                Text("Check the resort for current openings and measured snow.").font(.caption).foregroundStyle(ink.muted)
                HStack(spacing:16) {
                    if let url = Resort.web(r.report) { Link(destination:url) { Label("Conditions ↗",systemImage:"list.bullet.clipboard") } }
                    if let url = Resort.web(r.camera) { Link(destination:url) { Label("Mountain cams ↗",systemImage:"video") } }
                }.fontWeight(.medium)
            }.frame(maxWidth:.infinity,alignment:.leading).padding(12).snowCard(ink,radius:11)
        }
    }
    var comparison:some View {
        VStack(alignment:.leading,spacing:12) {
            Text("Summit forecasts").font(.title2.bold())
            Text("Forecast snowfall and peak gusts by mountain.").font(.caption).foregroundStyle(ink.muted)
            ForEach(model.favorites) { r in
                let key = Forecast.key(r,true)
                let f = model.snapshots[key]
                Button { model.top = true; model.select(r) } label:{
                    VStack(alignment:.leading,spacing:8) {
                        HStack { Text(r.name).bold(); Spacer(); Image(systemName:"chevron.right") }
                        if let f {
                            let day = f.next(model.now,24)
                            Text("24h  "+model.units.snow(day.centimeters)+"     72h  "+model.units.snow(f.next(model.now,72).centimeters))
                            Text("Gusts  "+model.units.speed(day.peakGust)+"  ·  "+f.fetched.local("MMM d, HH:mm z",r)).font(.caption).foregroundStyle(ink.muted)
                            if f.stale(at:model.now) || model.errors[key] != nil { Text("Stale or offline").foregroundStyle(ink.caution) }
                        } else { Text(model.forecastError(for:key) ?? "Waiting for forecast…").foregroundStyle(ink.muted) }
                    }.padding(12).snowCard(ink,radius:10)
                }.buttonStyle(.plain)
            }
        }
    }
    var provenance:some View {
        VStack(alignment:.leading,spacing:10) {
            Text("Forecast sources").font(.headline)
            Text("Open-Meteo · Best Match weather models. Hourly values are estimates. They cannot confirm operating status or measured snow.")
            if let r = model.resort {
                Text("Resort point: \(r.latitude.formatted()), \(r.longitude.formatted()) · \(r.zone). Both levels use this location with separate elevation adjustments.")
                if let f = model.snapshot { Text("Fetched "+f.fetched.local("MMM d, HH:mm z",r)+" · issue time unavailable") }
            }
            Text("Snow is summed from preceding-hour amounts. Partial hours are prorated. Night covers the remaining 6 PM–6 AM local window. Days run midnight to midnight. A dash means unavailable.")
            Link("Open-Meteo ↗",destination:URL(string:"https://open-meteo.com/en/docs")!)
            Link("CC BY 4.0 · converted and aggregated ↗",destination:URL(string:"https://creativecommons.org/licenses/by/4.0/")!)
        }.font(.callout).fixedSize(horizontal:false,vertical:true).padding(16).frame(width:315)
    }
}
