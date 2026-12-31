#if DEBUG
import SwiftUI
extension Store {
    func demoForecast() {
        demo = true
        let r = Resort.catalog[1]
        add(r); add(Resort.catalog[0]); add(Resort.catalog[2]); select(r)
        let midnight = r.calendar.startOfDay(for:now)
        var hours:[Hour] = []
        for i in 0..<220 {
            let end = midnight.addingTimeInterval(3600*Double(i))
            let snow = [0.3,0.53,0,0.14,0.21,0.33,0.05,0,0,0][i/24]
            let t = -6 + sin(Double(i-9)*Double.pi/12)*3
            hours.append(Hour(end:end,snow:snow,rain:0,temp:t,feels:t-4,wind:19,gust:33,direction:60,code:73))
        }
        for r in favorites {
            for top in [true,false] {
                var f = Forecast(resort:r,top:top,fetched:now,hours:hours)
                let baseline=f.reading.totals
                f.models=SnowModels(fetched:now,totals:baseline.mapValues { ["GFS":$0*0.9,"ECMWF":$0*1.1,"ICON":$0] })
                f.history=[SnowReading(fetched:now.addingTimeInterval(-86400),totals:baseline.mapValues{$0*0.7}),f.reading]
                snapshots[f.key] = f
            }
        }
        changed?()
    }
}
struct SnowbarPreviews:PreviewProvider {
    @MainActor static var previews:some View {
        let m = Store(isolated:true)
        m.demoForecast()
        return Dashboard(model:m).frame(width:392,height:624).preferredColorScheme(.dark)
    }
}
#endif
