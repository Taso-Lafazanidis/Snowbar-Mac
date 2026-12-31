import Foundation

private func ridgeCovers(_ map:SkiMap)->Bool {
    let line=map.ridge.points
    let step=line[1].x-line[0].x
    guard step>0,line.allSatisfy({$0.x.isFinite && $0.y.isFinite}) else {return false}
    for path in map.paths {
        for p in path.points {
            let t=(CGFloat(p[0])-line[0].x)/step
            let i=Int(t)
            guard i>=0,i+1<line.count else { return false }
            let y=line[i].y+(line[i+1].y-line[i].y)*(t-CGFloat(i))
            if y>CGFloat(p[1]) {return false}
        }
    }
    return true
}

func mapChecks() throws {
    let atlas=TrailAtlas(directory:URL(fileURLWithPath:"Resources",isDirectory:true))
    try expect(atlas.index.count>4000,"offline atlas loaded")
    let expectedRuns=["vail": 209, "beaver-creek": 156, "breckenridge": 127, "keystone": 150, "crested-butte": 254, "park-city": 340, "heavenly": 131, "northstar": 92, "kirkwood": 75, "stevens-pass": 74, "stowe": 128, "okemo": 134, "mount-snow": 91, "mount-sunapee": 75, "attitash": 72, "wildcat": 48, "crotched": 25, "hunter": 57, "liberty": 22, "roundtop": 22, "whitetail": 24, "jack-frost": 21, "big-boulder": 18, "seven-springs": 50, "laurel-mountain": 21, "hidden-valley-pa": 30, "afton-alps": 38, "mt-brighton": 25, "wilmot": 22, "alpine-valley-oh": 9, "boston-mills": 7, "brandywine": 11, "mad-river": 14, "hidden-valley-mo": 13, "snow-creek": 13, "paoli-peaks": 13, "telluride": 137, "whistler":545]
    let epic=Resort.catalog.filter{$0.epic != nil}
    try expect(epic.count==38 && Set(epic.map(\.id))==Set(expectedRuns.keys),"37 US destinations plus Whistler Blackcomb")
    try expect(Resort.catalog.count==41 && Set(Resort.catalog.map(\.id)).count==41,"three existing non-Epic resorts retained")
    try expect(Resort.catalog.filter{$0.matches("Epic",epicOnly:false)}.count==38 && !Resort.catalog[0].matches("",epicOnly:true),"Epic filter")
    let wb=epic.first{$0.id=="whistler"}!
    try expect(wb.matches("Whistler Mountain",epicOnly:true) && wb.matches("Blackcomb BC Canada",epicOnly:true) && wb.zone=="America/Vancouver" && !wb.region.contains("USA"),"Whistler search and Pacific time")
    try expect(abs(wb.base-675)<1 && abs(wb.summit-2182)<1 && wb.valid,"Whistler Village and Peak Lookout forecast elevations")
    try expect(epic.filter{$0.matches("Hidden Valley MO",epicOnly:true)}.map(\.id)==["hidden-valley-mo"],"distinguish Hidden Valley by state")
    try expect(Set(EpicMountain.all.map(\.area)).count==38 && epic.allSatisfy{Resort.web($0.epic?.map) != nil && Resort.web($0.camera) != nil && Resort.web($0.report) != nil},"independent map IDs and HTTPS links")
    try expect(Resort.catalog.count==41 && Resort.catalog.allSatisfy{TrailFeed.covers($0.id)} && !TrailFeed.covers("custom"),"trail reports cover every built-in mountain only")
    for resort in Resort.catalog {
        let candidates=atlas.nearby(resort)
        try expect(candidates.count==1 && candidates.first?.resort==resort.id,"verified area lookup "+resort.name)
        let map=try atlas.load(candidates[0])
        try expect(map.namedRuns.count >= (expectedRuns[resort.id] ?? 50) && map.paths.contains(where:{$0.isLift}),"runs and lifts "+resort.name)
        if let spec=resort.epic {
            try expect(spec.area==candidates[0].id && candidates[0].distance(resort)<5,"correct atlas coordinates "+resort.name)
            let scenes=MapScene.scenes(map,area:candidates[0])
            let sectors=["park-city":["Park City","Canyons"],"keystone":["Dercum","North Peak","Outback"],
                         "vail":["Front","Bowls","Blue Sky"],"mount-snow":["Front","North","Sunbrook"],
                         "stevens-pass":["Front","Mill Valley"],"hunter":["Trail map"]]
            try expect(scenes.map(\.title)==(sectors[resort.id] ?? ["Front"]),"only mountain areas "+resort.name)
            try expect(scenes.count==MapScene.areaCount(resort.id),"area count "+resort.name)
            let rendered=scenes.flatMap{$0.map.paths}
            try expect(Set(scenes.flatMap{$0.map.namedRuns})==Set(map.namedRuns),"all named runs in illustrations "+resort.name)
            try expect(rendered.map(\.name).sorted()==map.paths.map(\.name).sorted(),"all trail and lift segments retained "+resort.name)
            for scene in scenes {
                let probe=scene.projection(size:CGSize(width:332,height:214),zoom:1.8,pan:CGSize(width:27,height:-20))
                let points=(0..<24).map{CGPoint(x:($0*73)%332,y:($0*29)%214)}
                try expect(scene.names==scene.map.namedRuns && points.allSatisfy{
                    scene.nearest($0,using:probe)==probe.nearest($0,in:scene.map)
                },"cached names and hover match full search "+resort.name+" "+scene.title)
            }
            if resort.id=="whistler" {
                let wb=scenes[0].map
                let stations=wb.markers.map{wb.paths[$0].points.last![0]}
                try expect(stations.count==2 && stations[0]+600<stations[1] && wb.paths.contains{$0.name=="Peak 2 Peak Gondola"},"Blackcomb left, Whistler right, connecting gondola retained")
            }
            if resort.id != "hunter" {
                for scene in scenes {
                    let view=scene.map
                    let fit=TrailProjection(view,size:CGSize(width:320,height:214))
                    let zoomed=TrailProjection(view,size:CGSize(width:338,height:347),zoom:2,pan:CGSize(width:15,height:25))
                    try expect(!view.namedRuns.isEmpty && !view.markers.isEmpty && (sectors[resort.id] != nil || view.markers.count==spec.anchors.count),"retain runs and lift anchors "+resort.name+" "+scene.title)
                    try expect(ridgeCovers(view) && view.paths.allSatisfy{$0.points.allSatisfy{CGRect(x:0,y:0,width:320,height:214).contains(fit.point($0))}},"ridge and fit "+resort.name+" "+scene.title)
                    let run=view.paths.first{!$0.isLift}!
                    let point=run.points[run.points.count/2]
                    try expect(zoomed.nearest(zoomed.point(point),in:view) != nil,"zoomed selection "+resort.name+" "+scene.title)
                }
            }
        }
        let base=TrailProjection(map,size:CGSize(width:320,height:214))
        let zoom=TrailProjection(map,size:CGSize(width:320,height:214),zoom:2.6,pan:CGSize(width:40,height:-60))
        try expect(map.hunterPanorama == (resort.id=="hunter"),"panorama only on Hunter · "+resort.name)
        if resort.id=="hunter" {
            try expect(map.paths.count==80 && map.namedRuns.count==57,"Hunter preserves all mapped runs and lifts")
            let upper=map.paths.filter{ $0.isLift && ["F Lift","Kaatskill Flyer"].contains($0.name) }
            try expect(upper.count==2,"Hunter summit terminals present")
            let tops=upper.map{base.point($0.points.last!)}
            let crest=map.ridge.points.map(base.project).filter{ $0.x>=tops.map(\.x).min()! && $0.x<=tops.map(\.x).max()! }
            let highest=map.ridge.points.map(base.project).map(\.y).min()!
            try expect(!crest.isEmpty && crest.allSatisfy{$0.y-highest<1.5} && tops.allSatisfy{(0...10).contains($0.y-highest)},"flat summit above F and KF")
            for lift in upper {
                let b=base.summitBadge(lift)!.rect
                let hit=base.nearest(CGPoint(x:b.midX,y:b.midY),in:map)
                try expect(hit.map{map.paths[$0].name}==lift.name,"summit marker hit · "+lift.name)
            }
            let west=map.paths.first{$0.name=="Zephyr Express"}!
            let north=map.paths.first{$0.name=="Northern Express"}!
            try expect(west.points.first![1]>west.points.last![1] && north.points.first![1]>west.points.first![1],"Hunter West descends toward the right and North base is below it")
        }
        let peak=map.ridge.points.min{ $0.y<$1.y }!
        try expect(ridgeCovers(map) && base.project(peak).y>0,"visible crest above trails "+resort.name)
        let offset=zoom.project(peak).x-zoom.center.x
        try expect(abs(offset-(base.project(peak).x-base.center.x)*2.6)<0.001,"ridge follows pan and zoom "+resort.name)
        let paths=map.paths.filter{!$0.isLift}
        try expect(paths.allSatisfy{$0.points.allSatisfy{CGRect(x:0,y:0,width:320,height:214).contains(base.point($0))}},"map fits "+resort.name)
        let mid=paths[0].points[paths[0].points.count/2]
        try expect(zoom.nearest(zoom.point(mid),in:map) != nil,"multi-segment selection at zoom "+resort.name)
    }
    var custom=r
    custom.id="local-mountain"
    try expect(atlas.nearby(custom).contains{$0.resort=="hunter"},"nearby custom area")
    if let hunter=atlas.nearby(custom).first(where:{$0.resort=="hunter"}) {
        custom.latitude=hunter.lat
        custom.longitude=hunter.lon
        try expect(atlas.nearby(custom).first?.resort=="hunter" && atlas.nearby(custom).first?.resort != custom.id,"allow a custom map picker even when a preset is closest")
    }
    custom.latitude=0;custom.longitude=0
    try expect(atlas.nearby(custom).isEmpty,"no nearby area")
    let trail=Trail(name:"Belt Parkway",grade:"intermediate",area:false,points:[[-200,0,90],[200,0,45]])
    let segment=Trail(name:"Belt Parkway",grade:"easy",area:false,points:[[200,0,45],[300,0,36]])
    let lift=Trail(name:"Belt Parkway",grade:"lift",area:false,points:[[300,0,36],[200,0,45]])
    let unnamed=Trail(name:"",grade:"easy",area:false,points:segment.points)
    try expect(trail.sameRoute(as:segment) && !trail.sameRoute(as:lift) && !unnamed.sameRoute(as:unnamed),"pin groups matching trail segments but separates lifts and unnamed paths")
    let mini=SkiMap(north:0,paths:[trail])
    let projection=TrailProjection(mini,size:CGSize(width:300,height:200))
    let point=projection.point([0,0,0])
    try expect(projection.nearest(point,in:mini)==0,"hit halfway along segment")
    try expect(projection.nearest(CGPoint(x:point.x,y:point.y+9),in:mini)==nil,"miss off the run")
    let json = """
    {"resort":"\(r.id)","checked_at":"2026-12-12T14:20:00.000Z","trails":[{"name":"Belt Parkway","open":true,"groomed":false,"last_observed_at":"2026-12-12T14:18:34.753Z"}]}
    """
    let page=try TrailStatus.parse(Data(json.utf8),resort:r)
    func lookup(_ rows:[RunReport])->RunReport? { RunReport.match(trail,rows:rows,now:now,resort:r) }
    try expect(lookup(page.rows)?.open==true && lookup(page.rows)?.groomed==false,"open and ungroomed are independent")
    let report=RunReport(mountain:r.id,name:"BELT PARKWAY",open:false,groomed:true,last_observed_at:"2026-12-12T14:14:01Z")
    try expect(lookup([report])?.open==false && lookup([report])?.groomed==true,"closed and groomed")
    let missing=RunReport(mountain:r.id,name:"Belt Parkway",open:nil,groomed:nil,last_observed_at:report.last_observed_at)
    try expect(lookup([missing]) != nil && lookup([missing])?.open==nil && lookup([missing])?.groomed==nil,"nullable flags")
    try expect(lookup([report,missing])==nil,"ambiguous duplicate rejected")
    try expect(lookup([RunReport(mountain:r.id,name:trail.name,open:true,groomed:true,last_observed_at:"2026-12-12T11:00:00Z")])?.open==true,"earlier report from the same day accepted")
    for ts in ["2026-12-12T07:00:00Z","2026-12-12T15:30:00Z","unknown"] {
        try expect(lookup([RunReport(mountain:r.id,name:trail.name,open:true,groomed:true,last_observed_at:ts)])==nil,"unusable source time "+ts)
    }
    try expect(lookup([RunReport(mountain:"other",name:trail.name,open:true,groomed:true,last_observed_at:report.last_observed_at)])==nil,"cross-resort match rejected")
    try expect(lookup([RunReport(mountain:r.id,name:"Lower Belt Parkway",open:true,groomed:true,last_observed_at:report.last_observed_at)])==nil,"partial name rejected")
    if CommandLine.arguments.contains("--all-maps") {
        for area in atlas.index {
            let map=try atlas.load(area)
            if !ridgeCovers(map) { try expect(false,"ridge alignment "+area.name) }
        }
        try expect(true,"all \(atlas.index.count) map records decode with ridges above trails")
    }
}

