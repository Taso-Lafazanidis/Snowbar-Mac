import Foundation

struct SnowStation: Codable, Sendable {
    let id,name:String
    let lat,lon,meters,km:Double
    let hour:Int // 24 denotes midnight at the end of the reported date
    var canada:Bool { id=="CA1108906" }
}

struct SnowVerification: Codable, Sendable {
    static let names=["Best Match"]+SnowModels.names
    static let archive=["Best Match","GFS","ICON"]
    let station:SnowStation
    var checked:Date
    var actual=[Date:Double]()
    var archived=[Date:[String:Double]]()
    var saved=[Date:[String:Double]]()
    var issued=[Date:Date]()
    var delayed=false
    var trials:[SmartTrial]?

    struct Scores {
        let days:[Date]
        let errors:[(name:String,cm:Double)]
    }
    func scores(live:Bool,snowOnly:Bool) -> Scores {
        let forecasts=live ? saved:archived
        let names=live ? Self.names:Self.archive
        let days=actual.keys.filter { date in
            guard let row=forecasts[date], !snowOnly || actual[date,default:0]>0 else {return false}
            return names.allSatisfy { row[$0] != nil }
        }.sorted(by:>)
        guard !days.isEmpty else {return Scores(days:[],errors:[])}
        var errors=[(name:String,cm:Double)]()
        for name in names {
            var sum=0.0
            for day in days { sum += abs(actual[day]! - forecasts[day]![name]!) }
            errors.append((name,sum/Double(days.count)))
        }
        return Scores(days:days,errors:errors.sorted{$0.cm==$1.cm ? $0.name<$1.name:$0.cm<$1.cm})
    }
}

// Public station records only. Never substitute modeled precipitation or snow depth.
enum SnowCheck {
    typealias Reports=(station:SnowStation,amounts:[Date:Double])
    static func url(_ base:String,_ args:[String:String]) -> URL {
        var c=URLComponents(string:base)!
        c.queryItems=args.sorted{$0.key<$1.key}.map{URLQueryItem(name:$0.key,value:$0.value)}
        return c.url!
    }
    static func observationURL(_ r:Resort,first:Date,last:Date) throws -> URL {
        let start=first.local("yyyy-MM-dd",r), end=last.local("yyyy-MM-dd",r)
        if r.id=="whistler" {
            return url("https://api.weather.gc.ca/collections/climate-daily/items",[
                "CLIMATE_IDENTIFIER":"1108906","datetime":start+"T00:00:00Z/"+end+"T23:59:59Z","limit":"100","f":"json"])
        }
        let x=r.longitude,y=r.latitude
        let box=[x-0.24,y-0.17,x+0.24,y+0.17].map{String($0)}.joined(separator:",")
        let params:[String:Any]=["bbox":box,"sdate":start,"edate":end,"meta":"uid,ll,name,elev,sids","elems":[["name":"snow","add":"t,f"]]]
        let data=try JSONSerialization.data(withJSONObject:params)
        return url("https://data.rcc-acis.org/MultiStnData",["params":String(decoding:data,as:UTF8.self)])
    }

    static func reports(_ data:Data,_ r:Resort,first:Date,preferred:String?) throws -> Reports? {
        typealias Object=[String:Any]
        let root=try JSONSerialization.jsonObject(with:data) as? Object
        let cal=r.calendar
        func distance(_ lat:Double,_ lon:Double)->Double {
            111.2*hypot(lat-r.latitude,(lon-r.longitude)*cos(r.latitude * .pi/180))
        }
        if r.id=="whistler" {
            guard let features=root?["features"] as? [Object] else {throw FetchError.invalid}
            let s=SnowStation(id:"CA1108906",name:"Whistler Roundhouse",lat:50.067778,lon:-122.947222,meters:1835,km:distance(50.067778,-122.947222),hour:24)
            var amounts=[Date:Double]()
            for item in features {
                guard let p=item["properties"] as? Object,p["CLIMATE_IDENTIFIER"] as? String=="1108906",
                      let year=p["LOCAL_YEAR"] as? Int,let month=p["LOCAL_MONTH"] as? Int,let day=p["LOCAL_DAY"] as? Int,
                      let start=cal.date(from:DateComponents(year:year,month:month,day:day)),
                      let end=cal.date(byAdding:.day,value:1,to:start),end.timeIntervalSince(start)==86400,
                      let value=p["TOTAL_SNOW"] as? Double,(0...500).contains(value) else {continue}
                let flag=p["TOTAL_SNOW_FLAG"] as? String ?? ""
                if flag.isEmpty || flag=="T" {amounts[end]=flag=="T" ? 0:value}
            }
            return amounts.isEmpty ? nil:(s,amounts)
        }
        guard let rows=root?["data"] as? [Object] else {throw FetchError.invalid}
        var candidates=[Reports]()
        for row in rows {
            guard let meta=row["meta"] as? Object,let id=meta["uid"] as? Int,
                  let name=meta["name"] as? String,let ll=meta["ll"] as? [Double],ll.count==2,
                  let feet=meta["elev"] as? Double,(-1000...20000).contains(feet),
                  let values=row["data"] as? [[[Any]]],values.count<=32 else {continue}
            let km=distance(ll[1],ll[0])
            guard km<=16.09 else {continue}
            var groups=[Int:[Date:Double]]()
            for (i,day) in values.enumerated() {
                guard let v=day.first,v.count==3,let amount=v[0] as? String,
                      let hour=v[1] as? Int,(1...24).contains(hour),let flag=v[2] as? String,
                      [""," ","T"].contains(flag),let inches=Double(amount),(0...150).contains(inches),
                      let midnight=cal.date(byAdding:.day,value:i,to:first),
                      let end=cal.date(byAdding:.hour,value:hour,to:midnight),
                      cal.component(.hour,from:end)==hour%24,
                      let start=cal.date(byAdding:.day,value:-1,to:end),end.timeIntervalSince(start)==86400 else {continue}
                groups[hour,default:[:]][end]=flag=="T" ? 0:inches*2.54
            }
            guard let batch=groups.max(by:{$0.value.count<$1.value.count}),batch.value.count>=3 else {continue}
            let station=SnowStation(id:String(id),name:name.capitalized,lat:ll[1],lon:ll[0],meters:feet*0.3048,km:km,hour:batch.key)
            candidates.append((station,batch.value))
        }
        func cost(_ a:Reports)->Double {
            a.station.km + abs(a.station.meters-r.base)/150 + Double(30-a.amounts.count)*0.25
        }
        return candidates.first{$0.station.id==preferred} ?? candidates.min{cost($0)<cost($1)}
    }

    static func forecastURL(_ s:SnowStation,archive:Bool,first:Date,last:Date)->URL {
        var args=["latitude":String(s.lat),"longitude":String(s.lon),"elevation":String(s.meters.rounded()),
                  "timeformat":"unixtime","timezone":"GMT","models":"best_match,gfs_global,ecmwf_ifs025,icon_global"]
        if archive {
            let f=DateFormatter()
            f.locale=Locale(identifier:"en_US_POSIX")
            f.timeZone = .gmt
            f.dateFormat="yyyy-MM-dd"
            args["start_date"]=f.string(from:first.addingTimeInterval(-86400))
            args["end_date"]=f.string(from:last)
            args["hourly"]="snowfall_previous_day1"
        } else {
            args["hourly"]="snowfall"
            args["forecast_days"]="8"
            args["models"]? += ",gem_global"
        }
        return url(archive ? "https://previous-runs-api.open-meteo.com/v1/forecast":"https://api.open-meteo.com/v1/forecast",args)
    }

    static func totals(_ data:Data,ends:[Date],archive:Bool) throws -> [Date:[String:Double]] {
        let p=try JSONDecoder().decode(OpenMeteo.Payload.self,from:data)
        guard p.utc_offset_seconds==0,p.hourly_units["time"]=="unixtime",
              let times=p.hourly["time"],(24...900).contains(times.count) else {throw FetchError.invalid}
        var indices=[Double:Int]()
        for (i,time) in times.enumerated() {
            guard let t=time,t.truncatingRemainder(dividingBy:3600)==0,indices[t]==nil else {throw FetchError.invalid}
            indices[t]=i
        }
        var result=[Date:[String:Double]]()
        for (name,model) in zip(SnowVerification.names+["GEM"],["best_match"]+OpenMeteo.modelIDs+["gem_global"]) {
            let key=(archive ? "snowfall_previous_day1_":"snowfall_")+model
            guard p.hourly_units[key]=="cm",let series=p.hourly[key],series.count==times.count else {continue}
            for end in ends {
                let values=(0..<24).compactMap { h -> Double? in
                    guard let i=indices[end.timeIntervalSince1970-Double(h*3600)],
                          let cm=series[i],(0...2000).contains(cm) else {return nil}
                    return cm
                }
                if values.count==24 {result[end,default:[:]][name]=values.reduce(0,+)}
            }
        }
        guard !result.isEmpty else {throw FetchError.invalid}
        return result
    }
}

// Shadow trials are immutable. They never feed the menu, chart or confidence range.
struct SmartTrial: Codable, Sendable {
    static let leads=[1,3,5]
    let end,issued:Date
    let lead:Int
    let inputs:[String:Double]
    let baseline,equal,smart:Double
    let samples:Int

    static func predict(end:Date,issued:Date,lead:Int,inputs:[String:Double],
                        history:[SmartTrial],actual:[Date:Double]) -> SmartTrial? {
        let names=inputs.keys.sorted()
        let ahead=end.timeIntervalSince(issued)/86400
        guard leads.contains(lead),ahead>Double(lead),ahead<=Double(lead+1),
              let baseline=inputs["Best Match"],names.count>=3,
              inputs.values.allSatisfy({$0.isFinite && $0>=0}) else {return nil}
        // Only use prior reports with a full day's buffer for publication.
        let prior=history.filter { t in
            let age=issued.timeIntervalSince(t.end)/86400
            return t.lead==lead && age>=1 && age<=90 && actual[t.end] != nil &&
                names.allSatisfy{t.inputs[$0] != nil}
        }.sorted{$0.end<$1.end}
        let count=Double(names.count)
        let equal=names.reduce(0.0){$0+inputs[$1]!}/count
        let errors=names.map { name in
            prior.reduce(0.0){$0+abs($1.inputs[name]!-actual[$1.end]!)}
        }
        let pooled=errors.reduce(0,+)/count/Double(max(1,prior.count))
        // Ten neutral days shrink small samples toward equal weights.
        // A 0.5 cm floor prevents a dry streak from dominating.
        let weights=errors.map { 1/(0.5+($0+10*pooled)/Double(prior.count+10)) }
        let weighted=zip(names,weights).reduce(0.0){$0+inputs[$1.0]! * $1.1}/weights.reduce(0,+)
        return SmartTrial(end:end,issued:issued,lead:lead,inputs:inputs,baseline:baseline,
                          equal:equal,smart:prior.isEmpty ? equal:weighted,samples:prior.count)
    }
}

extension SnowVerification {
    func smartScores(lead:Int,snowOnly:Bool) -> Scores {
        let matched=(trials ?? []).filter { trial in
            guard trial.lead==lead,let cm=actual[trial.end] else {return false}
            return !snowOnly || cm>0
        }
        guard !matched.isEmpty else {return Scores(days:[],errors:[])}
        let methods:[(String,KeyPath<SmartTrial,Double>)]=[("Best Match",\.baseline),("Equal",\.equal),("Smart",\.smart)]
        let errors=methods.map { name,path in
            let sum=matched.reduce(0.0){$0+abs($1[keyPath:path]-actual[$1.end]!)}
            return (name,sum/Double(matched.count))
        }
        return Scores(days:matched.map(\.end).sorted(by:>),errors:errors)
    }

    mutating func saveTrial(end:Date,issued stamp:Date,lead:Int,row:[String:Double]) {
        let prior=trials ?? []
        guard !prior.contains(where:{$0.end==end && $0.lead==lead}),
              let trial=SmartTrial.predict(end:end,issued:stamp,lead:lead,inputs:row,history:prior,actual:actual) else {return}
        trials=prior+[trial]
    }
}
